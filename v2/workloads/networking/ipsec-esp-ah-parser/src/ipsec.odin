package main

import "core:mem"

MAX_SA :: 64
REPLAY_WORDS :: 4 // 256-bit anti-replay window
REPLAY_WIN :: u64(REPLAY_WORDS * 64)

PROTO_ESP :: u8(50)
PROTO_AH  :: u8(51)

SaMode :: enum u8 {
	Transport = 0,
	Tunnel    = 1,
}

SecurityAssoc :: struct {
	spi:         u32,
	dst_ip:      u32,
	proto:       u8,
	mode:        SaMode,
	esn_enabled: bool,
	icv_len:     u8,
	iv_len:      u8,
	key_hi:      u64,
	key_lo:      u64,
	last_seq:    u64,
	bitmap:      [REPLAY_WORDS]u64,
	accepted:    u32,
	replayed:    u32,
	stale:       u32,
	auth_fail:   u32,
	pad_fail:    u32,
	bytes_dec:   u64,
}

SaTable :: struct {
	entries: [MAX_SA]SecurityAssoc,
	used:    [MAX_SA]bool,
}

sa_table_init :: proc "contextless" (t: ^SaTable) {
	mem.zero(t, size_of(SaTable))
}

sa_insert :: proc "contextless" (t: ^SaTable, sa: SecurityAssoc) -> bool {
	h := (sa.spi ~ (sa.dst_ip * 2654435761)) & (MAX_SA - 1)
	for step := 0; step < MAX_SA; step += 1 {
		idx := (int(h) + step) & (MAX_SA - 1)
		if !t.used[idx] {
			t.entries[idx] = sa
			t.used[idx] = true
			return true
		}
	}
	return false
}

sa_lookup :: proc "contextless" (t: ^SaTable, spi: u32, dst_ip: u32) -> ^SecurityAssoc {
	h := (spi ~ (dst_ip * 2654435761)) & (MAX_SA - 1)
	for step := 0; step < MAX_SA; step += 1 {
		idx := (int(h) + step) & (MAX_SA - 1)
		if !t.used[idx] {
			return nil
		}
		if t.entries[idx].spi == spi && t.entries[idx].dst_ip == dst_ip {
			return &t.entries[idx]
		}
	}
	return nil
}

read_be32 :: proc "contextless" (b: []u8, off: int) -> u32 {
	return (u32(b[off]) << 24) | (u32(b[off + 1]) << 16) | (u32(b[off + 2]) << 8) | u32(b[off + 3])
}

write_be32 :: proc "contextless" (b: []u8, off: int, v: u32) {
	b[off]     = u8(v >> 24)
	b[off + 1] = u8(v >> 16)
	b[off + 2] = u8(v >> 8)
	b[off + 3] = u8(v)
}

rotl64 :: proc "contextless" (x: u64, r: uint) -> u64 {
	return (x << r) | (x >> (64 - r))
}

// Keyed 64-bit MAC (SipHash-style mixing) incorporating implicit 32-bit ESN high word.
compute_ipsec_icv64 :: proc "contextless" (key_hi: u64, key_lo: u64, data: []u8, seq_hi: u32) -> u64 {
	v0 := u64(0x736f6d6570736575) ~ key_lo
	v1 := u64(0x646f72616e646f6d) ~ key_hi
	v2 := u64(0x6c7967656e657261) ~ (u64(seq_hi) << 32 | u64(len(data)))
	v3 := u64(0x7465646279746573) ~ key_lo ~ key_hi

	i := 0
	for i + 8 <= len(data) {
		m := u64(data[i]) |
			(u64(data[i + 1]) << 8) |
			(u64(data[i + 2]) << 16) |
			(u64(data[i + 3]) << 24) |
			(u64(data[i + 4]) << 32) |
			(u64(data[i + 5]) << 40) |
			(u64(data[i + 6]) << 48) |
			(u64(data[i + 7]) << 56)
		v3 ~= m
		v0 += v1; v1 = rotl64(v1, 13); v1 ~= v0; v0 = rotl64(v0, 32)
		v2 += v3; v3 = rotl64(v3, 16); v3 ~= v2
		v0 += v3; v3 = rotl64(v3, 21); v3 ~= v0
		v2 += v1; v1 = rotl64(v1, 17); v1 ~= v2; v2 = rotl64(v2, 32)
		v0 ~= m
		i += 8
	}

	tail := u64(len(data)) << 56
	for k := 0; i + k < len(data); k += 1 {
		tail |= u64(data[i + k]) << uint(k * 8)
	}
	v3 ~= tail
	for r := 0; r < 2; r += 1 {
		v0 += v1; v1 = rotl64(v1, 13); v1 ~= v0; v0 = rotl64(v0, 32)
		v2 += v3; v3 = rotl64(v3, 16); v3 ~= v2
		v0 += v3; v3 = rotl64(v3, 21); v3 ~= v0
		v2 += v1; v1 = rotl64(v1, 17); v1 ~= v2; v2 = rotl64(v2, 32)
	}
	return v0 ~ v1 ~ v2 ~ v3
}

// RFC 4303 Appendix A.2.1 64-bit ESN reconstruction from wire 32-bit sequence number.
reconstruct_esn :: proc "contextless" (sa: ^SecurityAssoc, seq_lo: u32) -> (u64, bool) {
	if !sa.esn_enabled {
		return u64(seq_lo), true
	}
	tl := u32(sa.last_seq & 0xFFFF_FFFF)
	th := u32(sa.last_seq >> 32)
	win_m1 := u32(REPLAY_WIN - 1)

	seq_hi: u32
	if tl >= win_m1 {
		if seq_lo >= tl - win_m1 {
			seq_hi = th
		} else {
			seq_hi = th + 1
		}
	} else {
		if seq_lo >= tl - win_m1 { // unsigned wraparound: [2^32 - (W-1 - tl), 2^32 - 1]
			if th == 0 {
				return 0, false
			}
			seq_hi = th - 1
		} else {
			seq_hi = th
		}
	}
	return (u64(seq_hi) << 32) | u64(seq_lo), true
}

replay_check_only :: proc "contextless" (sa: ^SecurityAssoc, seq: u64) -> (is_ok: bool, is_stale: bool) {
	if seq == 0 {
		return false, true
	}
	if seq > sa.last_seq {
		return true, false
	}
	diff := sa.last_seq - seq
	if diff >= REPLAY_WIN {
		return false, true
	}
	word_idx := int(diff >> 6)
	bit_idx := uint(diff & 63)
	if (sa.bitmap[word_idx] & (u64(1) << bit_idx)) != 0 {
		return false, false
	}
	return true, false
}

replay_commit :: proc "contextless" (sa: ^SecurityAssoc, seq: u64) {
	if seq > sa.last_seq {
		shift := seq - sa.last_seq
		if shift >= REPLAY_WIN {
			for w := 0; w < REPLAY_WORDS; w += 1 {
				sa.bitmap[w] = 0
			}
		} else {
			word_shift := int(shift >> 6)
			bit_shift := uint(shift & 63)
			for w := REPLAY_WORDS - 1; w >= 0; w -= 1 {
				src := w - word_shift
				val := u64(0)
				if src >= 0 {
					val = sa.bitmap[src] << bit_shift
					if bit_shift > 0 && src - 1 >= 0 {
						val |= sa.bitmap[src - 1] >> (64 - bit_shift)
					}
				}
				sa.bitmap[w] = val
			}
		}
		sa.bitmap[0] |= 1
		sa.last_seq = seq
	} else {
		diff := sa.last_seq - seq
		word_idx := int(diff >> 6)
		bit_idx := uint(diff & 63)
		sa.bitmap[word_idx] |= (u64(1) << bit_idx)
	}
}

ParseOutcome :: enum u8 {
	Accepted  = 0,
	NoSA      = 1,
	BadHeader = 2,
	Stale     = 3,
	Replay    = 4,
	AuthFail  = 5,
	BadPad    = 6,
}

process_ipsec_packet :: proc "contextless" (
	table: ^SaTable,
	pkt: []u8,
	dst_ip: u32,
	proto: u8,
	out_plain: []u8,
) -> (outcome: ParseOutcome, seq64: u64, plain_len: int, next_hdr: u8) {
	if len(pkt) < 12 {
		return .BadHeader, 0, 0, 0
	}

	if proto == PROTO_AH {
		next_hdr = pkt[0]
		ah_words := int(pkt[1]) + 2
		ah_len := ah_words * 4
		if ah_len < 12 || ah_len > len(pkt) {
			return .BadHeader, 0, 0, 0
		}
		spi := read_be32(pkt, 4)
		seq_lo := read_be32(pkt, 8)
		sa := sa_lookup(table, spi, dst_ip)
		if sa == nil || sa.proto != PROTO_AH {
			return .NoSA, 0, 0, 0
		}
		icv_off := 12
		icv_end := icv_off + int(sa.icv_len)
		if icv_end > ah_len {
			sa.auth_fail += 1
			return .BadHeader, 0, 0, 0
		}
		cand_seq, esn_ok := reconstruct_esn(sa, seq_lo)
		if !esn_ok {
			sa.stale += 1
			return .Stale, 0, 0, 0
		}
		rep_ok, is_stale := replay_check_only(sa, cand_seq)
		if !rep_ok {
			if is_stale {
				sa.stale += 1
				return .Stale, cand_seq, 0, 0
			}
			sa.replayed += 1
			return .Replay, cand_seq, 0, 0
		}

		// Copy packet to scratch to zero ICV for authentication verification.
		if len(pkt) > len(out_plain) {
			return .BadHeader, cand_seq, 0, 0
		}
		copy(out_plain[:len(pkt)], pkt)
		wire_icv := read_be32(out_plain[:], icv_off)
		wire_icv_lo := read_be32(out_plain[:], icv_off + 4)
		expected_wire := (u64(wire_icv) << 32) | u64(wire_icv_lo)
		mem.zero(&out_plain[icv_off], int(sa.icv_len))
		calc := compute_ipsec_icv64(sa.key_hi, sa.key_lo, out_plain[:len(pkt)], u32(cand_seq >> 32))
		if calc != expected_wire {
			sa.auth_fail += 1
			return .AuthFail, cand_seq, 0, 0
		}

		replay_commit(sa, cand_seq)
		payload_len := len(pkt) - ah_len
		copy(out_plain[:payload_len], pkt[ah_len:])
		sa.accepted += 1
		sa.bytes_dec += u64(payload_len)
		return .Accepted, cand_seq, payload_len, next_hdr
	}

	if proto == PROTO_ESP {
		spi := read_be32(pkt, 0)
		seq_lo := read_be32(pkt, 4)
		sa := sa_lookup(table, spi, dst_ip)
		if sa == nil || sa.proto != PROTO_ESP {
			return .NoSA, 0, 0, 0
		}
		hdr_len := 8 + int(sa.iv_len)
		if len(pkt) < hdr_len + 2 + int(sa.icv_len) {
			sa.auth_fail += 1
			return .BadHeader, 0, 0, 0
		}
		cand_seq, esn_ok := reconstruct_esn(sa, seq_lo)
		if !esn_ok {
			sa.stale += 1
			return .Stale, 0, 0, 0
		}
		rep_ok, is_stale := replay_check_only(sa, cand_seq)
		if !rep_ok {
			if is_stale {
				sa.stale += 1
				return .Stale, cand_seq, 0, 0
			}
			sa.replayed += 1
			return .Replay, cand_seq, 0, 0
		}

		icv_off := len(pkt) - int(sa.icv_len)
		wire_icv := (u64(read_be32(pkt, icv_off)) << 32) | u64(read_be32(pkt, icv_off + 4))
		calc := compute_ipsec_icv64(sa.key_hi, sa.key_lo, pkt[:icv_off], u32(cand_seq >> 32))
		if calc != wire_icv {
			sa.auth_fail += 1
			return .AuthFail, cand_seq, 0, 0
		}

		enc_len := icv_off - hdr_len
		if enc_len < 2 || enc_len > len(out_plain) {
			sa.pad_fail += 1
			return .BadPad, cand_seq, 0, 0
		}
		// Decrypt ciphertext with deterministic keystream derived from key + IV + seq64
		iv_hash := u64(0)
		for k := 0; k < int(sa.iv_len); k += 1 {
			iv_hash = (iv_hash << 8) ~ u64(pkt[8 + k])
		}
		ks := sa.key_lo ~ sa.key_hi ~ cand_seq ~ iv_hash
		for i := 0; i < enc_len; i += 1 {
			if (i & 7) == 0 {
				ks = rotl64(ks * 0x9E3779B97F4A7C15 + 0xBF58476D1CE4E5B9, 17)
			}
			shift := uint((i & 7) * 8)
			out_plain[i] = pkt[hdr_len + i] ~ u8(ks >> shift)
		}

		// Validate RFC 4303 ESP trailer: Pad Length + Next Header + monotonic padding bytes
		pad_len := int(out_plain[enc_len - 2])
		next_hdr = out_plain[enc_len - 1]
		if pad_len + 2 > enc_len {
			sa.pad_fail += 1
			return .BadPad, cand_seq, 0, 0
		}
		plain_sz := enc_len - 2 - pad_len
		for p := 0; p < pad_len; p += 1 {
			if out_plain[plain_sz + p] != u8(p + 1) {
				sa.pad_fail += 1
				return .BadPad, cand_seq, 0, 0
			}
		}

		replay_commit(sa, cand_seq)
		// Sign-extended QoS/ECN delta adjustment fold in tunnel mode
		if sa.mode == .Tunnel && plain_sz >= 20 {
			ecn_signed := i64(i8(out_plain[1]))
			sa.bytes_dec += u64(plain_sz) + u64(ecn_signed & 3)
		} else {
			sa.bytes_dec += u64(plain_sz)
		}
		sa.accepted += 1
		return .Accepted, cand_seq, plain_sz, next_hdr
	}

	return .BadHeader, 0, 0, 0
}
