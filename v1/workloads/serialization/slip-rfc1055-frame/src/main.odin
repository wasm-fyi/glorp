package main

g_pkt:     [1024]u8
g_wire:    [2100]u8
g_dec_buf: [1024]u8
g_stream:  [8192]u8
g_decoder: Slip_Decoder

fnv1a64_bytes :: proc "contextless" (h: u64, data: []u8) -> u64 {
	acc := h
	for b in data {
		acc ~= u64(b)
		acc *= 0x100000001b3
	}
	return acc
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

bytes_eq :: proc "contextless" (a, b: []u8) -> bool {
	if len(a) != len(b) do return false
	for i in 0..<len(a) {
		if a[i] != b[i] do return false
	}
	return true
}

verify_rfc1055_vectors :: proc "contextless" () -> bool {
	raw := [5]u8{SLIP_END, SLIP_ESC, SLIP_ESC_END, SLIP_ESC_ESC, 0x41}
	exp := [8]u8{
		SLIP_END,
		SLIP_ESC, SLIP_ESC_END,
		SLIP_ESC, SLIP_ESC_ESC,
		SLIP_ESC_END,
		SLIP_ESC_ESC,
		0x41,
	}
	// Encode with leading END -> 1 + 7 + 1 = 9 bytes
	n, ok := slip_encode(raw[:], g_wire[:], true)
	if !ok || n != 9 do return false
	if g_wire[0] != SLIP_END || g_wire[8] != SLIP_END do return false
	if !bytes_eq(g_wire[1:8], exp[1:]) do return false

	slip_decoder_init(&g_decoder, u32(len(g_dec_buf)))
	ev, plen, used := slip_decode_feed(&g_decoder, g_wire[:n], g_dec_buf[:])
	if ev != .Packet_Ready || plen != 5 || used != int(n) do return false
	if !bytes_eq(g_dec_buf[:plen], raw[:]) do return false

	// Malformed escape sequence: ESC followed by 0x41 or ESC followed by END
	bad1 := [4]u8{0x01, SLIP_ESC, 0x41, SLIP_END}
	slip_decoder_init(&g_decoder, u32(len(g_dec_buf)))
	ev1, _, _ := slip_decode_feed(&g_decoder, bad1[:], g_dec_buf[:])
	if ev1 != .Malformed_Escape do return false

	bad2 := [3]u8{0x01, SLIP_ESC, SLIP_END}
	slip_decoder_init(&g_decoder, u32(len(g_dec_buf)))
	ev2, _, _ := slip_decode_feed(&g_decoder, bad2[:], g_dec_buf[:])
	if ev2 != .Malformed_Escape do return false

	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_rfc1055_vectors() do return 0

	checksum: u64 = 0xcbf29ce484222325
	seed: u64 = 0x534c49505f313035
	chunk_steps := [5]int{1, 3, 5, 11, 23}

	for round in 0..<256 {
		r := splitmix64(&seed)
		pkt_len := 24 + int(r % 512)

		// Generate IP-like packet rich in END/ESC/ESC_END/ESC_ESC bytes
		for i in 0..<pkt_len {
			v := splitmix64(&seed)
			switch v & 7 {
			case 0:
				g_pkt[i] = SLIP_END
			case 1:
				g_pkt[i] = SLIP_ESC
			case 2:
				g_pkt[i] = SLIP_ESC_END
			case 3:
				g_pkt[i] = SLIP_ESC_ESC
			case:
				g_pkt[i] = u8((v >> 8) & 0xff)
			}
		}

		wlen, ok := slip_encode(g_pkt[:pkt_len], g_wire[:], (round & 1) == 0)
		if !ok do return 0

		// Decode in UART-like chunks
		slip_decoder_init(&g_decoder, u32(len(g_dec_buf)))
		step := chunk_steps[round % len(chunk_steps)]
		pos := 0
		decoded_ok := false
		for pos < int(wlen) {
			end := pos + step
			if end > int(wlen) do end = int(wlen)
			ev, plen, consumed := slip_decode_feed(&g_decoder, g_wire[pos:end], g_dec_buf[:])
			pos += consumed
			if ev == .Malformed_Escape || ev == .Buffer_Overflow do return 0
			if ev == .Packet_Ready {
				if int(plen) != pkt_len || !bytes_eq(g_dec_buf[:plen], g_pkt[:pkt_len]) do return 0
				decoded_ok = true
				break
			}
		}
		if !decoded_ok || pos != int(wlen) do return 0

		checksum = fnv1a64_bytes(checksum, g_wire[:wlen])
		checksum ~= u64(pkt_len) << u32(round & 15)
		checksum *= 0x100000001b3
	}

	return checksum
}
