package main

import "core:mem"

Router :: struct {
	store:    SlabStore,
	ring:     OpaqueRing,
	out_buf:  [32768]u8,
	out_pos:  u32,
	bin_ok:   u32,
	bin_err:  u32,
	meta_ok:  u32,
	meta_err: u32,
}

router_init :: proc "contextless" (r: ^Router) {
	slab_init(&r.store)
	opaque_ring_init(&r.ring)
	r.out_pos = 0
	r.bin_ok = 0
	r.bin_err = 0
	r.meta_ok = 0
	r.meta_err = 0
}

emit_bytes :: proc "contextless" (r: ^Router, data: []u8) -> u32 {
	if r.out_pos + u32(len(data)) > len(r.out_buf) {
		r.out_pos = 0
	}
	off := r.out_pos
	copy(r.out_buf[off : off + u32(len(data))], data)
	r.out_pos += u32(len(data))
	return off
}

emit_u64_ascii :: proc "contextless" (r: ^Router, v_in: u64) {
	tmp: [24]u8
	v := v_in
	n := 0
	if v == 0 {
		tmp[0] = '0'
		n = 1
	} else {
		for v > 0 {
			tmp[n] = u8('0' + (v % 10))
			v /= 10
			n += 1
		}
	}
	rev: [24]u8
	for i := 0; i < n; i += 1 {
		rev[i] = tmp[n - 1 - i]
	}
	emit_bytes(r, rev[:n])
}

format_u64_ascii :: proc "contextless" (v_in: u64, dst: []u8) -> int {
	tmp: [24]u8
	v := v_in
	n := 0
	if v == 0 {
		tmp[0] = '0'
		n = 1
	} else {
		for v > 0 {
			tmp[n] = u8('0' + (v % 10))
			v /= 10
			n += 1
		}
	}
	for i := 0; i < n; i += 1 {
		dst[i] = tmp[n - 1 - i]
	}
	return n
}

emit_bin_response :: proc "contextless" (
	r: ^Router,
	opcode: u8,
	status: BinStatus,
	opaque: u32,
	cas: u64,
	extras: []u8,
	val: []u8,
) {
	tot := 24 + len(extras) + len(val)
	if r.out_pos + u32(tot) > len(r.out_buf) {
		r.out_pos = 0
	}
	off := int(r.out_pos)
	hdr := BinHeader{
		magic      = BIN_RESP_MAGIC,
		opcode     = opcode,
		key_len    = 0,
		extras_len = u8(len(extras)),
		data_type  = 0,
		status_vb  = u16(status),
		body_len   = u32(len(extras) + len(val)),
		opaque     = opaque,
		cas        = cas,
	}
	encode_bin_header(r.out_buf[off : off + 24], hdr)
	if len(extras) > 0 {
		copy(r.out_buf[off + 24 : off + 24 + len(extras)], extras)
	}
	if len(val) > 0 {
		copy(r.out_buf[off + 24 + len(extras) : off + tot], val)
	}
	r.out_pos += u32(tot)
	opaque_ring_push(&r.ring, OpaqueEntry{
		is_binary = true,
		opcode    = opcode,
		opaque    = opaque,
		status    = u16(status),
		resp_off  = u32(off),
		resp_len  = u32(tot),
	})
}

process_binary_stream :: proc "contextless" (r: ^Router, stream: []u8) {
	off := 0
	for off + 24 <= len(stream) {
		hdr, ok := decode_bin_header(stream[off:])
		if !ok || hdr.magic != BIN_REQ_MAGIC {
			r.bin_err += 1
			break
		}
		frame_end := off + 24 + int(hdr.body_len)
		if frame_end > len(stream) {
			r.bin_err += 1
			break
		}
		ext_off := off + 24
		key_off := ext_off + int(hdr.extras_len)
		val_off := key_off + int(hdr.key_len)
		if val_off > frame_end {
			r.bin_err += 1
			break
		}
		extras := stream[ext_off:key_off]
		key := stream[key_off:val_off]
		val := stream[val_off:frame_end]
		off = frame_end

		r.store.now_tick += 1
		switch BinOpcode(hdr.opcode) {
		case .Get, .GetQ, .Gat:
			if hdr.opcode == u8(BinOpcode.Gat) && len(extras) >= 4 {
				// Update expiration first
				idx := slab_find(&r.store, key)
				if idx >= 0 {
					ttl := rd_be32(extras, 0)
					r.store.items[idx].expire_tick = 0 if ttl == 0 else (r.store.now_tick + u64(ttl))
				}
			}
			idx := slab_find(&r.store, key)
			if idx < 0 {
				r.bin_err += 1
				if hdr.opcode != u8(BinOpcode.GetQ) {
					emit_bin_response(r, hdr.opcode, .KeyNotFound, hdr.opaque, 0, nil, nil)
				}
			} else {
				it := &r.store.items[idx]
				it.hits += 1
				fbuf: [4]u8
				wr_be32(fbuf[:], 0, it.flags)
				vslice := r.store.arena[it.val_off : it.val_off + it.val_len]
				emit_bin_response(r, hdr.opcode, .Ok, hdr.opaque, it.cas, fbuf[:], vslice)
				r.bin_ok += 1
			}
		case .Set, .SetQ, .Add, .Replace:
			if len(extras) < 8 {
				r.bin_err += 1
				emit_bin_response(r, hdr.opcode, .InvalidArgs, hdr.opaque, 0, nil, nil)
				continue
			}
			flags := rd_be32(extras, 0)
			ttl := rd_be32(extras, 4)
			mode := u8('S')
			if hdr.opcode == u8(BinOpcode.Add) { mode = 'A' }
			if hdr.opcode == u8(BinOpcode.Replace) { mode = 'R' }
			stored, st, ncas := slab_upsert(&r.store, key, val, flags, ttl, hdr.cas, mode)
			if stored {
				r.bin_ok += 1
				if hdr.opcode != u8(BinOpcode.SetQ) {
					emit_bin_response(r, hdr.opcode, .Ok, hdr.opaque, ncas, nil, nil)
				}
			} else {
				r.bin_err += 1
				emit_bin_response(r, hdr.opcode, st, hdr.opaque, 0, nil, nil)
			}
		case .Delete:
			st := slab_delete(&r.store, key, hdr.cas)
			if st == .Ok {
				r.bin_ok += 1
			} else {
				r.bin_err += 1
			}
			emit_bin_response(r, hdr.opcode, st, hdr.opaque, 0, nil, nil)
		case .Increment, .Decrement:
			if len(extras) < 20 {
				r.bin_err += 1
				continue
			}
			delta := rd_be64(extras, 0)
			init_val := rd_be64(extras, 8)
			ttl := rd_be32(extras, 16)
			idx := slab_find(&r.store, key)
			cur: u64 = init_val
			if idx >= 0 {
				it := &r.store.items[idx]
				vslice := r.store.arena[it.val_off : it.val_off + it.val_len]
				if parsed, pok := parse_u64_ascii(vslice); pok {
					if hdr.opcode == u8(BinOpcode.Increment) {
						cur = parsed + delta
					} else {
						cur = 0 if parsed < delta else (parsed - delta)
					}
				}
			}
			num_ascii: [24]u8
			nlen := format_u64_ascii(cur, num_ascii[:])
			_, _, ncas := slab_upsert(&r.store, key, num_ascii[:nlen], 0, ttl, hdr.cas, 'S')
			out8: [8]u8
			wr_be64(out8[:], 0, cur)
			emit_bin_response(r, hdr.opcode, .Ok, hdr.opaque, ncas, nil, out8[:])
			r.bin_ok += 1
		case .Noop:
			emit_bin_response(r, hdr.opcode, .Ok, hdr.opaque, 0, nil, nil)
			r.bin_ok += 1
		case .Quit:
			emit_bin_response(r, hdr.opcode, .Ok, hdr.opaque, 0, nil, nil)
			return
		}
	}
}

process_meta_stream :: proc "contextless" (r: ^Router, stream: []u8) {
	cursor := 0
	for cursor < len(stream) {
		req, ok := parse_meta_command(stream, &cursor)
		if !ok {
			r.meta_err += 1
			break
		}
		r.store.now_tick += 1
		key := stream[req.key_off : req.key_off + u32(req.key_len)]
		resp_start := r.out_pos

		switch req.kind {
		case .None:
		case .Mn:
			emit_bytes(r, transmute([]u8)string("MN\r\n"))
			r.meta_ok += 1
		case .Mg:
			idx := slab_find(&r.store, key)
			if idx < 0 {
				if req.has_vivify {
					_, _, _ = slab_upsert(&r.store, key, transmute([]u8)string("0"), 0, req.vivify_ttl, 0, 'A')
				}
				if !req.quiet {
					emit_bytes(r, transmute([]u8)string("EN"))
					if req.has_opaque {
						emit_bytes(r, transmute([]u8)string(" O"))
						emit_bytes(r, stream[req.opaque_off : req.opaque_off + u32(req.opaque_len)])
					}
					emit_bytes(r, transmute([]u8)string("\r\n"))
				}
				r.meta_err += 1
			} else {
				it := &r.store.items[idx]
				it.hits += 1
				if req.has_ttl && req.ttl >= 0 {
					it.expire_tick = 0 if req.ttl == 0 else (r.store.now_tick + u64(req.ttl))
				}
				emit_bytes(r, transmute([]u8)string(req.want_value ? "VA " : "HD"))
				if req.want_value {
					emit_u64_ascii(r, u64(it.val_len))
				}
				if req.want_cas {
					emit_bytes(r, transmute([]u8)string(" c"))
					emit_u64_ascii(r, it.cas)
				}
				if req.want_flags {
					emit_bytes(r, transmute([]u8)string(" f"))
					emit_u64_ascii(r, u64(it.flags))
				}
				if req.want_hit {
					emit_bytes(r, transmute([]u8)string(it.hits > 1 ? " h1" : " h0"))
				}
				if req.has_opaque {
					emit_bytes(r, transmute([]u8)string(" O"))
					emit_bytes(r, stream[req.opaque_off : req.opaque_off + u32(req.opaque_len)])
				}
				emit_bytes(r, transmute([]u8)string("\r\n"))
				if req.want_value {
					vslice := r.store.arena[it.val_off : it.val_off + it.val_len]
					emit_bytes(r, vslice)
					emit_bytes(r, transmute([]u8)string("\r\n"))
				}
				r.meta_ok += 1
			}
		case .Ms:
			val := stream[req.data_off : req.data_off + req.data_len]
			mode := req.mode if req.mode != 0 else u8('S')
			ttl := u32(req.ttl) if (req.has_ttl && req.ttl > 0) else u32(0)
			cflags := req.client_flags if req.has_flags else u32(0)
			cas := req.cas if req.has_cas else u64(0)
			stored, st, ncas := slab_upsert(&r.store, key, val, cflags, ttl, cas, mode)
			if stored {
				r.meta_ok += 1
				if !req.quiet {
					emit_bytes(r, transmute([]u8)string("HD"))
					if req.want_cas {
						emit_bytes(r, transmute([]u8)string(" c"))
						emit_u64_ascii(r, ncas)
					}
					if req.has_opaque {
						emit_bytes(r, transmute([]u8)string(" O"))
						emit_bytes(r, stream[req.opaque_off : req.opaque_off + u32(req.opaque_len)])
					}
					emit_bytes(r, transmute([]u8)string("\r\n"))
				}
			} else {
				r.meta_err += 1
				code := "NF" if st == .KeyNotFound else ("EX" if st == .KeyExists else "NS")
				emit_bytes(r, transmute([]u8)string(code))
				emit_bytes(r, transmute([]u8)string("\r\n"))
			}
		case .Md:
			cas := req.cas if req.has_cas else u64(0)
			st := slab_delete(&r.store, key, cas)
			if st == .Ok {
				r.meta_ok += 1
				if !req.quiet {
					emit_bytes(r, transmute([]u8)string("HD\r\n"))
				}
			} else {
				r.meta_err += 1
				emit_bytes(r, transmute([]u8)string(st == .KeyNotFound ? "NF\r\n" : "EX\r\n"))
			}
		case .Ma:
			idx := slab_find(&r.store, key)
			cur := req.initial
			if idx >= 0 {
				it := &r.store.items[idx]
				vslice := r.store.arena[it.val_off : it.val_off + it.val_len]
				if parsed, pok := parse_u64_ascii(vslice); pok {
					delta := req.delta if req.delta > 0 else 1
					if req.mode == 'D' {
						cur = 0 if parsed < delta else (parsed - delta)
					} else {
						cur = parsed + delta
					}
				}
			}
			nbuf: [24]u8
			nlen := format_u64_ascii(cur, nbuf[:])
			ttl := u32(req.ttl) if (req.has_ttl && req.ttl > 0) else u32(0)
			_, _, ncas := slab_upsert(&r.store, key, nbuf[:nlen], 0, ttl, 0, 'S')
			r.meta_ok += 1
			if !req.quiet {
				emit_bytes(r, transmute([]u8)string("VA "))
				emit_u64_ascii(r, u64(nlen))
				if req.want_cas {
					emit_bytes(r, transmute([]u8)string(" c"))
					emit_u64_ascii(r, ncas)
				}
				emit_bytes(r, transmute([]u8)string("\r\n"))
				emit_bytes(r, nbuf[:nlen])
				emit_bytes(r, transmute([]u8)string("\r\n"))
			}
		}

		if r.out_pos > resp_start {
			opaque_ring_push(&r.ring, OpaqueEntry{
				is_binary = false,
				opcode    = u8(req.kind),
				opaque    = u32(req.opaque_len),
				status    = 0,
				resp_off  = resp_start,
				resp_len  = r.out_pos - resp_start,
			})
		}
	}
}
