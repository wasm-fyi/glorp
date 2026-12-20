package main

import "base:intrinsics"

SmileEventKind :: enum u8 {
	StartObject = 0,
	EndObject   = 1,
	StartArray  = 2,
	EndArray    = 3,
	FieldName   = 4,
	StringVal   = 5,
	IntVal      = 6,
	FloatVal    = 7,
	BoolVal     = 8,
	NullVal     = 9,
	BinaryVal   = 10,
}

SmileEvent :: struct {
	kind:     SmileEventKind,
	bytes:    []u8,
	int_val:  i64,
	flt_val:  f64,
	bool_val: bool,
}

SmileVisitor :: struct {
	hash:        u64,
	objects:     u32,
	arrays:      u32,
	fields:      u32,
	strings:     u32,
	ints:        u32,
	floats:      u32,
	binaries:    u32,
	byte_total:  u64,
}

EventHandlerFn :: #type proc "contextless" (v: ^SmileVisitor, ev: ^SmileEvent)

mix_fnv64 :: #force_inline proc "contextless" (h_in, val: u64) -> u64 {
	return (h_in ~ val) * 1099511628211
}

on_start_object :: proc "contextless" (v: ^SmileVisitor, ev: ^SmileEvent) {
	v.objects += 1
	v.hash = mix_fnv64(v.hash, 0xFA00 + u64(v.objects))
}

on_end_object :: proc "contextless" (v: ^SmileVisitor, ev: ^SmileEvent) {
	v.hash = mix_fnv64(v.hash, 0xFB00)
}

on_start_array :: proc "contextless" (v: ^SmileVisitor, ev: ^SmileEvent) {
	v.arrays += 1
	v.hash = mix_fnv64(v.hash, 0xF800 + u64(v.arrays))
}

on_end_array :: proc "contextless" (v: ^SmileVisitor, ev: ^SmileEvent) {
	v.hash = mix_fnv64(v.hash, 0xF900)
}

on_field_name :: proc "contextless" (v: ^SmileVisitor, ev: ^SmileEvent) {
	v.fields += 1
	v.byte_total += u64(len(ev.bytes))
	for b in ev.bytes {
		v.hash = mix_fnv64(v.hash, u64(b) + 0x100)
	}
}

on_string_val :: proc "contextless" (v: ^SmileVisitor, ev: ^SmileEvent) {
	v.strings += 1
	v.byte_total += u64(len(ev.bytes))
	for b in ev.bytes {
		v.hash = mix_fnv64(v.hash, u64(b))
	}
}

on_int_val :: proc "contextless" (v: ^SmileVisitor, ev: ^SmileEvent) {
	v.ints += 1
	v.hash = mix_fnv64(v.hash, transmute(u64)ev.int_val)
}

on_float_val :: proc "contextless" (v: ^SmileVisitor, ev: ^SmileEvent) {
	v.floats += 1
	v.hash = mix_fnv64(v.hash, transmute(u64)ev.flt_val)
}

on_bool_val :: proc "contextless" (v: ^SmileVisitor, ev: ^SmileEvent) {
	v.hash = mix_fnv64(v.hash, ev.bool_val ? 0x23 : 0x22)
}

on_null_val :: proc "contextless" (v: ^SmileVisitor, ev: ^SmileEvent) {
	v.hash = mix_fnv64(v.hash, 0x21)
}

on_binary_val :: proc "contextless" (v: ^SmileVisitor, ev: ^SmileEvent) {
	v.binaries += 1
	v.byte_total += u64(len(ev.bytes))
	for b in ev.bytes {
		v.hash = mix_fnv64(v.hash, u64(b) ~ 0x5A)
	}
}

// Function pointer dispatch table triggers reference-types call_indirect table
@(rodata)
EVENT_HANDLERS := [11]EventHandlerFn{
	on_start_object,
	on_end_object,
	on_start_array,
	on_end_array,
	on_field_name,
	on_string_val,
	on_int_val,
	on_float_val,
	on_bool_val,
	on_null_val,
	on_binary_val,
}

SmileDecoder :: struct {
	data:         []u8,
	pos:          int,
	share_names:  bool,
	share_values: bool,
	raw_binary:   bool,
	key_table:    StringRingTable,
	val_table:    StringRingTable,
	scratch_bin:  [256]u8,
}

dec_read_byte :: #force_inline proc "contextless" (d: ^SmileDecoder) -> (u8, bool) {
	if d.pos >= len(d.data) {
		return 0, false
	}
	b := d.data[d.pos]
	d.pos += 1
	return b, true
}

dec_read_vint64 :: proc "contextless" (d: ^SmileDecoder) -> (u64, bool) {
	acc := u64(0)
	for step := 0; step < 10; step += 1 {
		b, ok := dec_read_byte(d)
		if !ok {
			return 0, false
		}
		if (b & 0x80) != 0 {
			acc = (acc << 6) | u64(b & 0x3F)
			return acc, true
		}
		acc = (acc << 7) | u64(b & 0x7F)
	}
	return 0, false
}

dec_read_slice :: proc "contextless" (d: ^SmileDecoder, n: int) -> ([]u8, bool) {
	if n < 0 || d.pos + n > len(d.data) {
		return nil, false
	}
	s := d.data[d.pos : d.pos + n]
	d.pos += n
	return s, true
}

dec_read_until_fc :: proc "contextless" (d: ^SmileDecoder) -> ([]u8, bool) {
	start := d.pos
	for d.pos < len(d.data) {
		if d.data[d.pos] == TOKEN_STRING_END {
			s := d.data[start:d.pos]
			d.pos += 1
			return s, true
		}
		d.pos += 1
	}
	return nil, false
}

MAX_NESTING :: 32

ContainerKind :: enum u8 {
	Object = 0,
	Array  = 1,
}

dec_decode_stream :: proc "contextless" (d: ^SmileDecoder, data: []u8, visitor: ^SmileVisitor) -> bool {
	d.data = data
	d.pos = 0
	table_clear_all(&d.key_table)
	table_clear_all(&d.val_table)

	if len(data) < 4 {
		return false
	}
	if data[0] != SMILE_HEADER_0 || data[1] != SMILE_HEADER_1 || data[2] != SMILE_HEADER_2 {
		return false
	}
	flags := data[3]
	d.share_names  = (flags & SMILE_FLAG_SHARED_NAMES) != 0
	d.share_values = (flags & SMILE_FLAG_SHARED_VALUES) != 0
	d.raw_binary   = (flags & SMILE_FLAG_RAW_BINARY) != 0
	d.pos = 4

	stack: [MAX_NESTING]ContainerKind
	expect_key: [MAX_NESTING]bool
	depth := 0

	for d.pos < len(d.data) {
		tok, ok := dec_read_byte(d)
		if !ok {
			return false
		}
		if tok == TOKEN_END_OF_DOC {
			break
		}

		// Key mode when inside an object expecting a property name
		if depth > 0 && stack[depth - 1] == .Object && expect_key[depth - 1] {
			if tok == TOKEN_END_OBJECT {
				depth -= 1
				ev := SmileEvent{kind = .EndObject}
				EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
				continue
			}
			key_slice: []u8
			if tok == KEY_EMPTY_STRING {
				key_slice = d.data[0:0]
			} else if tok >= 0x30 && tok <= 0x33 {
				lo, ok2 := dec_read_byte(d)
				if !ok2 { return false }
				slot := (u16(tok & 0x03) << 8) | u16(lo)
				ks, ok3 := table_get(&d.key_table, slot)
				if !ok3 { return false }
				key_slice = ks
			} else if tok == KEY_LONG_UNICODE {
				ks, ok2 := dec_read_until_fc(d)
				if !ok2 { return false }
				key_slice = ks
				if d.share_names && len(key_slice) <= SMILE_MAX_STR_LEN {
					_ = table_add(&d.key_table, key_slice)
				}
			} else if tok >= 0x40 && tok <= 0x7F {
				slot := u16(tok - 0x40)
				ks, ok2 := table_get(&d.key_table, slot)
				if !ok2 { return false }
				key_slice = ks
			} else if tok >= 0x80 && tok <= 0xBF {
				n := int(tok - 0x80) + 1
				ks, ok2 := dec_read_slice(d, n)
				if !ok2 { return false }
				key_slice = ks
				if d.share_names {
					_ = table_add(&d.key_table, key_slice)
				}
			} else if tok >= 0xC0 && tok <= 0xF7 {
				n := int(tok - 0xC0) + 2
				ks, ok2 := dec_read_slice(d, n)
				if !ok2 { return false }
				key_slice = ks
				if d.share_names {
					_ = table_add(&d.key_table, key_slice)
				}
			} else {
				return false
			}
			ev := SmileEvent{kind = .FieldName, bytes = key_slice}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
			expect_key[depth - 1] = false
			continue
		}

		// Value mode
		if tok == TOKEN_END_ARRAY {
			if depth == 0 || stack[depth - 1] != .Array { return false }
			depth -= 1
			if depth > 0 && stack[depth - 1] == .Object {
				expect_key[depth - 1] = true
			}
			ev := SmileEvent{kind = .EndArray}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
			continue
		}
		if tok == TOKEN_END_OBJECT {
			if depth == 0 || stack[depth - 1] != .Object { return false }
			depth -= 1
			if depth > 0 && stack[depth - 1] == .Object {
				expect_key[depth - 1] = true
			}
			ev := SmileEvent{kind = .EndObject}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
			continue
		}

		if depth > 0 && stack[depth - 1] == .Object {
			expect_key[depth - 1] = true
		}

		if tok == TOKEN_START_OBJECT {
			if depth >= MAX_NESTING { return false }
			stack[depth] = .Object
			expect_key[depth] = true
			depth += 1
			ev := SmileEvent{kind = .StartObject}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
		} else if tok == TOKEN_START_ARRAY {
			if depth >= MAX_NESTING { return false }
			stack[depth] = .Array
			expect_key[depth] = false
			depth += 1
			ev := SmileEvent{kind = .StartArray}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
		} else if tok >= 0x01 && tok <= 0x1F {
			slot := u16(tok - 1)
			vs, ok2 := table_get(&d.val_table, slot)
			if !ok2 { return false }
			ev := SmileEvent{kind = .StringVal, bytes = vs}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
		} else if tok == TOKEN_MISC_EMPTY_STRING {
			ev := SmileEvent{kind = .StringVal, bytes = d.data[0:0]}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
		} else if tok == TOKEN_LITERAL_NULL {
			ev := SmileEvent{kind = .NullVal}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
		} else if tok == TOKEN_LITERAL_FALSE {
			ev := SmileEvent{kind = .BoolVal, bool_val = false}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
		} else if tok == TOKEN_LITERAL_TRUE {
			ev := SmileEvent{kind = .BoolVal, bool_val = true}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
		} else if tok == TOKEN_INT_32 {
			uv, ok2 := dec_read_vint64(d)
			if !ok2 { return false }
			ev := SmileEvent{kind = .IntVal, int_val = i64(zigzag_decode32(u32(uv)))}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
		} else if tok == TOKEN_INT_64 {
			uv, ok2 := dec_read_vint64(d)
			if !ok2 { return false }
			ev := SmileEvent{kind = .IntVal, int_val = zigzag_decode64(uv)}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
		} else if tok == TOKEN_FLOAT_64 {
			raw, ok2 := dec_read_slice(d, 10)
			if !ok2 { return false }
			bits := u64(raw[0] & 0x01) << 63
			for k := 0; k < 9; k += 1 {
				bits |= u64(raw[k + 1] & 0x7F) << u32(56 - k * 7)
			}
			ev := SmileEvent{kind = .FloatVal, flt_val = transmute(f64)bits}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
		} else if tok >= 0x40 && tok <= 0x5F {
			n := int(tok - 0x40) + 1
			vs, ok2 := dec_read_slice(d, n)
			if !ok2 { return false }
			if d.share_values { _ = table_add(&d.val_table, vs) }
			ev := SmileEvent{kind = .StringVal, bytes = vs}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
		} else if tok >= 0x60 && tok <= 0x7F {
			n := int(tok - 0x60) + 33
			vs, ok2 := dec_read_slice(d, n)
			if !ok2 { return false }
			if d.share_values { _ = table_add(&d.val_table, vs) }
			ev := SmileEvent{kind = .StringVal, bytes = vs}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
		} else if tok >= 0x80 && tok <= 0x9F {
			n := int(tok - 0x80) + 2
			vs, ok2 := dec_read_slice(d, n)
			if !ok2 { return false }
			if d.share_values { _ = table_add(&d.val_table, vs) }
			ev := SmileEvent{kind = .StringVal, bytes = vs}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
		} else if tok >= 0xA0 && tok <= 0xBF {
			n := int(tok - 0xA0) + 34
			vs, ok2 := dec_read_slice(d, n)
			if !ok2 { return false }
			if d.share_values { _ = table_add(&d.val_table, vs) }
			ev := SmileEvent{kind = .StringVal, bytes = vs}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
		} else if tok >= 0xC0 && tok <= 0xDF {
			zz := u32(tok - 0xC0)
			ev := SmileEvent{kind = .IntVal, int_val = i64(zigzag_decode32(zz))}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
		} else if tok == TOKEN_LONG_ASCII || tok == TOKEN_LONG_UNICODE {
			vs, ok2 := dec_read_until_fc(d)
			if !ok2 { return false }
			if d.share_values && len(vs) <= SMILE_MAX_STR_LEN { _ = table_add(&d.val_table, vs) }
			ev := SmileEvent{kind = .StringVal, bytes = vs}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
		} else if tok >= 0xEC && tok <= 0xEF {
			lo, ok2 := dec_read_byte(d)
			if !ok2 { return false }
			slot := (u16(tok & 0x03) << 8) | u16(lo)
			vs, ok3 := table_get(&d.val_table, slot)
			if !ok3 { return false }
			ev := SmileEvent{kind = .StringVal, bytes = vs}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
		} else if tok == TOKEN_RAW_BINARY {
			blen, ok2 := dec_read_vint64(d)
			if !ok2 { return false }
			bs, ok3 := dec_read_slice(d, int(blen))
			if !ok3 { return false }
			ev := SmileEvent{kind = .BinaryVal, bytes = bs}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
		} else if tok == TOKEN_BINARY_7BIT {
			blen, ok2 := dec_read_vint64(d)
			if !ok2 || blen > 256 { return false }
			out_len := int(blen)
			oi := 0
			for oi + 7 <= out_len {
				blk, ok3 := dec_read_slice(d, 8)
				if !ok3 { return false }
				d.scratch_bin[oi+0] = ((blk[0] & 0x7F) << 1) | ((blk[1] >> 6) & 0x01)
				d.scratch_bin[oi+1] = ((blk[1] & 0x3F) << 2) | ((blk[2] >> 5) & 0x03)
				d.scratch_bin[oi+2] = ((blk[2] & 0x1F) << 3) | ((blk[3] >> 4) & 0x07)
				d.scratch_bin[oi+3] = ((blk[3] & 0x0F) << 4) | ((blk[4] >> 3) & 0x0F)
				d.scratch_bin[oi+4] = ((blk[4] & 0x07) << 5) | ((blk[5] >> 2) & 0x1F)
				d.scratch_bin[oi+5] = ((blk[5] & 0x03) << 6) | ((blk[6] >> 1) & 0x3F)
				d.scratch_bin[oi+6] = ((blk[6] & 0x01) << 7) | (blk[7] & 0x7F)
				oi += 7
			}
			for oi < out_len {
				blk, ok3 := dec_read_slice(d, 2)
				if !ok3 { return false }
				d.scratch_bin[oi] = ((blk[0] & 0x7F) << 1) | (blk[1] & 0x01)
				oi += 1
			}
			ev := SmileEvent{kind = .BinaryVal, bytes = d.scratch_bin[:out_len]}
			EVENT_HANDLERS[int(ev.kind)](visitor, &ev)
		} else {
			return false
		}
	}
	return depth == 0
}
