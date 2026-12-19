package main

g_table: SaTable
g_pkt_buf: [2048]u8
g_plain_buf: [2048]u8

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

fnv1a64 :: proc "contextless" (h: u64, data: []u8) -> u64 {
	acc := h
	for i := 0; i < len(data); i += 1 {
		acc ~= u64(data[i])
		acc *= 1099511628211
	}
	return acc
}

build_esp_packet :: proc "contextless" (
	sa: ^SecurityAssoc,
	seq64: u64,
	payload_len: int,
	corrupt_pad: bool,
	corrupt_icv: bool,
	rng: ^u64,
	out: []u8,
) -> int {
	write_be32(out, 0, sa.spi)
	write_be32(out, 4, u32(seq64 & 0xFFFF_FFFF))
	iv_len := int(sa.iv_len)
	iv_hash := u64(0)
	for k := 0; k < iv_len; k += 1 {
		b := u8(splitmix64(rng))
		out[8 + k] = b
		iv_hash = (iv_hash << 8) ~ u64(b)
	}

	hdr_len := 8 + iv_len
	rem := (payload_len + 2) & 3
	pad_len := 0 if rem == 0 else (4 - rem)
	enc_len := payload_len + pad_len + 2

	for i := 0; i < payload_len; i += 1 {
		out[hdr_len + i] = u8((i * 13 + int(seq64)) & 0xFF)
	}
	if sa.mode == .Tunnel && payload_len >= 20 {
		out[hdr_len + 1] = u8(0x80 | (seq64 & 0x7F))
	}
	for p := 0; p < pad_len; p += 1 {
		out[hdr_len + payload_len + p] = u8(p + 1)
	}
	if corrupt_pad && pad_len > 0 {
		out[hdr_len + payload_len] ~= 0x55
	}
	out[hdr_len + payload_len + pad_len] = u8(pad_len)
	out[hdr_len + payload_len + pad_len + 1] = 4 if sa.mode == .Tunnel else 6

	ks := sa.key_lo ~ sa.key_hi ~ seq64 ~ iv_hash
	for i := 0; i < enc_len; i += 1 {
		if (i & 7) == 0 {
			ks = rotl64(ks * 0x9E3779B97F4A7C15 + 0xBF58476D1CE4E5B9, 17)
		}
		shift := uint((i & 7) * 8)
		out[hdr_len + i] ~= u8(ks >> shift)
	}

	icv_off := hdr_len + enc_len
	icv := compute_ipsec_icv64(sa.key_hi, sa.key_lo, out[:icv_off], u32(seq64 >> 32))
	if corrupt_icv {
		icv ~= 0x1234
	}
	write_be32(out, icv_off, u32(icv >> 32))
	write_be32(out, icv_off + 4, u32(icv))
	if sa.icv_len > 8 {
		write_be32(out, icv_off + 8, u32(icv >> 16))
		write_be32(out, icv_off + 12, u32(icv))
	}
	return icv_off + int(sa.icv_len)
}

build_ah_packet :: proc "contextless" (
	sa: ^SecurityAssoc,
	seq64: u64,
	payload_len: int,
	corrupt_icv: bool,
	out: []u8,
) -> int {
	ah_len := 12 + int(sa.icv_len)
	out[0] = 6 // TCP
	out[1] = u8((ah_len / 4) - 2)
	out[2] = 0
	out[3] = 0
	write_be32(out, 4, sa.spi)
	write_be32(out, 8, u32(seq64 & 0xFFFF_FFFF))
	for k := 0; k < int(sa.icv_len); k += 1 {
		out[12 + k] = 0
	}
	for i := 0; i < payload_len; i += 1 {
		out[ah_len + i] = u8((i * 29 + int(seq64)) & 0xFF)
	}
	tot := ah_len + payload_len
	icv := compute_ipsec_icv64(sa.key_hi, sa.key_lo, out[:tot], u32(seq64 >> 32))
	if corrupt_icv {
		icv ~= 0xCAFE
	}
	write_be32(out, 12, u32(icv >> 32))
	write_be32(out, 16, u32(icv))
	return tot
}

@(export)
benchmark :: proc "c" () -> u64 {
	sa_table_init(&g_table)
	rng: u64 = 0x49505345435F4553

	// Install 8 Security Associations across ESP Tunnel/Transport and AH
	for i := 0; i < 8; i += 1 {
		is_ah := (i & 3) == 3
		sa := SecurityAssoc{
			spi         = 0x1000_0000 + u32(i) * 0x0101_0011,
			dst_ip      = 0x0A00_0001 + u32(i),
			proto       = PROTO_AH if is_ah else PROTO_ESP,
			mode        = .Tunnel if (i & 1) == 0 else .Transport,
			esn_enabled = true,
			icv_len     = 16,
			iv_len      = 0 if is_ah else 8,
			key_hi      = splitmix64(&rng),
			key_lo      = splitmix64(&rng),
			last_seq    = 0x0000_0001_FFFF_FF80, // Close to 32-bit wraparound for ESN testing!
		}
		sa.bitmap[0] = 1
		sa_insert(&g_table, sa)
	}

	checksum: u64 = 14695981039346656037
	base_seq: u64 = 0x0000_0001_FFFF_FF81

	for step := 0; step < 640; step += 1 {
		sa_idx := step & 7
		spi := 0x1000_0000 + u32(sa_idx) * 0x0101_0011
		dst_ip := 0x0A00_0001 + u32(sa_idx)
		sa := sa_lookup(&g_table, spi, dst_ip)
		if sa == nil {
			continue
		}

		// Mix monotonic, out-of-order, ESN-wrapped, replay, and stale sequence numbers.
		seq64 := base_seq + u64(step / 4)
		if step % 17 == 5 {
			seq64 = sa.last_seq - 3 // out-of-order or replay
		} else if step % 29 == 13 {
			seq64 = sa.last_seq - 300 // stale outside 256-bit window
		} else if step % 13 == 7 && sa.last_seq > 12 {
			seq64 = sa.last_seq - 11 // valid out-of-order within window
		}

		corrupt_pad := (step % 41 == 37) && (sa.proto == PROTO_ESP)
		corrupt_icv := (step % 31 == 23)
		plen := 64 + ((step * 19) & 255)

		tot := 0
		if sa.proto == PROTO_ESP {
			tot = build_esp_packet(sa, seq64, plen, corrupt_pad, corrupt_icv, &rng, g_pkt_buf[:])
		} else {
			tot = build_ah_packet(sa, seq64, plen, corrupt_icv, g_pkt_buf[:])
		}

		outcome, dec_seq, dec_len, nh := process_ipsec_packet(
			&g_table,
			g_pkt_buf[:tot],
			dst_ip,
			sa.proto,
			g_plain_buf[:],
		)

		checksum ~= u64(outcome) | (u64(nh) << 8) | (u64(dec_len) << 16)
		checksum = rotl64(checksum, 7) ~ dec_seq
		if outcome == .Accepted && dec_len > 0 {
			checksum = fnv1a64(checksum, g_plain_buf[:dec_len])
		}
		checksum *= 1099511628211
	}

	for i := 0; i < MAX_SA; i += 1 {
		if g_table.used[i] {
			sa := &g_table.entries[i]
			checksum ~= sa.last_seq ~ sa.bytes_dec ~ (u64(sa.accepted) << 32) ~ u64(sa.replayed) ~ (u64(sa.stale) << 16)
			checksum *= 1099511628211
		}
	}
	return checksum
}
