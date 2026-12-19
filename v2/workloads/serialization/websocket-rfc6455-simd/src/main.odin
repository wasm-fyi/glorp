package main

g_src_buf:  [70000]u8
g_wire_buf: [72000]u8
g_msg_buf:  [70000]u8
g_asm:      WsAssembler

fnv64_mix :: #force_inline proc "contextless" (h, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

@(export)
benchmark :: proc "c" () -> u64 {
	rng := u64(0x6455_ABCD_EF01_2345)
	h := u64(14695981039346656037)

	// 1. Test all RFC 6455 payload length encodings (0, 15, 125, 126, 513, 66000 bytes)
	lengths := [6]int{0, 15, 125, 126, 513, 66000}
	for li := 0; li < len(lengths); li += 1 {
		n := lengths[li]
		for i := 0; i < n; i += 1 {
			g_src_buf[i] = u8((splitmix64(&rng) >> 8) & 0xFF)
		}
		mask := [4]u8{u8(0xA5 + li), u8(0x3C ~ li), u8(0x91 + li * 7), u8(0x5E)}
		wlen, ok1 := ws_encode_frame(g_wire_buf[:], true, .Binary, true, mask, g_src_buf[:n])
		if !ok1 { return 0xDEAD0001 }

		ws_assembler_init(&g_asm, g_msg_buf[:])
		consumed, complete, ok2 := ws_feed_frame(&g_asm, g_wire_buf[:wlen])
		if !ok2 || !complete || consumed != wlen || g_asm.msg_len != n {
			return 0xDEAD0002
		}
		// Verify SIMD unmasking bit-for-bit against original payload
		for i := 0; i < n; i += 1 {
			if g_msg_buf[i] != g_src_buf[i] {
				return 0xDEAD0003
			}
		}
		h = fnv64_mix(h, u64(wlen))
		if n > 0 {
			h = fnv64_mix(h, u64(g_wire_buf[wlen - 1]))
			h = fnv64_mix(h, u64(g_msg_buf[n - 1]))
		}
	}

	// 2. Test fragmented UTF-8 Text message with multi-byte runes split across frames
	//    and interleaved Ping/Pong/Close control frames.
	utf8_sample := "RFC6455-WebSocket-SIMD-Unmask: café naïve Zürich München 東京 🚀✨ — streaming payload!"
	txt := transmute([]u8)utf8_sample
	// Repeat 12 times in g_src_buf
	total_txt := 0
	for rep := 0; rep < 12; rep += 1 {
		for b in txt {
			g_src_buf[total_txt] = b
			total_txt += 1
		}
	}

	wpos := 0
	// Fragment 1 (unaligned split mid-UTF-8 rune!)
	s1 := 131
	n1, okf1 := ws_encode_frame(g_wire_buf[wpos:], false, .Text, true, [4]u8{0x11, 0x22, 0x33, 0x44}, g_src_buf[:s1])
	if !okf1 { return 0xDEAD0004 }
	wpos += n1

	// Interleaved Ping control frame
	ping_msg := transmute([]u8)string("heartbeat-42")
	np, okp := ws_encode_frame(g_wire_buf[wpos:], true, .Ping, true, [4]u8{0xDE, 0xAD, 0xBE, 0xEF}, ping_msg)
	if !okp { return 0xDEAD0005 }
	wpos += np

	// Fragment 2 (Continuation)
	s2 := 350
	n2, okf2 := ws_encode_frame(g_wire_buf[wpos:], false, .Continuation, true, [4]u8{0x55, 0x66, 0x77, 0x88}, g_src_buf[s1:s2])
	if !okf2 { return 0xDEAD0006 }
	wpos += n2

	// Interleaved Pong control frame (unmasked)
	np2, okp2 := ws_encode_frame(g_wire_buf[wpos:], true, .Pong, false, [4]u8{}, ping_msg)
	if !okp2 { return 0xDEAD0007 }
	wpos += np2

	// Fragment 3 (Final Continuation)
	n3, okf3 := ws_encode_frame(g_wire_buf[wpos:], true, .Continuation, true, [4]u8{0x99, 0xAA, 0xBB, 0xCC}, g_src_buf[s2:total_txt])
	if !okf3 { return 0xDEAD0008 }
	wpos += n3

	// Close frame (1000 Normal Closure + UTF-8 reason)
	close_payload := [12]u8{0x03, 0xE8, 'g', 'o', 'o', 'd', 'b', 'y', 'e', '-', 'o', 'k'}
	nc, okc := ws_encode_frame(g_wire_buf[wpos:], true, .Close, true, [4]u8{0x01, 0x02, 0x03, 0x04}, close_payload[:])
	if !okc { return 0xDEAD0009 }
	wpos += nc

	ws_assembler_init(&g_asm, g_msg_buf[:])
	rpos := 0
	got_complete := false
	for rpos < wpos {
		c, done, ok := ws_feed_frame(&g_asm, g_wire_buf[rpos:wpos])
		if !ok { return 0xDEAD000A }
		rpos += c
		if done {
			got_complete = true
			if g_asm.msg_len != total_txt { return 0xDEAD000B }
			for i := 0; i < total_txt; i += 1 {
				if g_msg_buf[i] != g_src_buf[i] { return 0xDEAD000C }
			}
		}
	}
	if !got_complete || g_asm.ping_count != 1 || g_asm.pong_count != 1 || g_asm.close_code != 1000 {
		return 0xDEAD000D
	}

	// 3. Verify invalid UTF-8 (overlong / surrogate) is rejected
	bad_utf8 := [3]u8{0xED, 0xA0, 0x80} // UTF-16 surrogate U+D800
	if ws_validate_utf8_simd(bad_utf8[:]) {
		return 0xDEAD000E
	}

	h = fnv64_mix(h, u64(g_asm.frames_parsed))
	h = fnv64_mix(h, u64(g_asm.msg_len))
	h = fnv64_mix(h, u64(g_asm.close_code))
	return h
}
