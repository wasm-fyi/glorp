package main

import "base:intrinsics"

g_parser: Sse_Parser
g_stream: [16384]u8
g_seed: u64 = 0x9E3779B97F4A7C15

copy_str_into_stream :: proc "contextless" (s: string, offset: int) -> int {
	n := len(s)
	for i := 0; i < n; i += 1 {
		g_stream[offset + i] = s[i]
	}
	return offset + n
}

append_hex_u32 :: proc "contextless" (val: u32, offset: int) -> int {
	hex := "0123456789abcdef"
	pos := offset
	for shift := 28; shift >= 0; shift -= 4 {
		nib := (val >> u32(shift)) & 0xF
		g_stream[pos] = hex[nib]
		pos += 1
	}
	return pos
}

build_sse_corpus :: proc "contextless" (seed_in: u64) -> int {
	pos := 0
	// Leading UTF-8 BOM
	g_stream[0] = 0xEF
	g_stream[1] = 0xBB
	g_stream[2] = 0xBF
	pos = 3

	// Mix of LF, CRLF, CR line endings, comments, multi-line data, single-space stripping, retry, id (including invalid NUL id!)
	pos = copy_str_into_stream(": heartbeat keepalive\r\n", pos)
	pos = copy_str_into_stream("retry: 1500\n", pos)
	pos = copy_str_into_stream("id: evt-0001\r", pos)
	pos = copy_str_into_stream("event: token_delta\r\n", pos)
	pos = copy_str_into_stream("data: {\"seq\":1,\"chunk\":\"hello \"}\n", pos)
	pos = copy_str_into_stream("data:  leading-space-preserved\r\n", pos)
	pos = copy_str_into_stream("data\r", pos)
	pos = copy_str_into_stream("\r\n", pos)

	// Comment-only block + empty dispatch (must clear event type without dispatching!)
	pos = copy_str_into_stream("event: stale_type\n", pos)
	pos = copy_str_into_stream(": no data field in this block\n\n", pos)

	// Next event has no event: field -> must default to "message", NOT "stale_type"
	pos = copy_str_into_stream("data: fallback-to-message\r\n\r\n", pos)

	// Invalid retry (non-digits) and invalid id (contains NUL) must leave previous retry=1500 and id="evt-0001" intact!
	pos = copy_str_into_stream("retry: 99ms\n", pos)
	pos = copy_str_into_stream("id: bad", pos)
	g_stream[pos] = 0
	pos += 1
	pos = copy_str_into_stream("id\n", pos)
	pos = copy_str_into_stream("data: verify-id-and-retry-preserved\n\n", pos)

	// Procedural edge telemetry stream (48 events -> ~6.5 KB) exercising SIMD128 16-byte EOL scan
	rng := seed_in
	for k := 0; k < 48; k += 1 {
		rng ~= rng << 13
		rng ~= rng >> 7
		rng ~= rng << 17
		pos = copy_str_into_stream(": stream-frame-sync-padding-bytes-for-simd-lane\r\n", pos)
		pos = copy_str_into_stream("id: msg-", pos)
		pos = append_hex_u32(u32(rng), pos)
		pos = copy_str_into_stream("\nevent: edge.metrics\r\n", pos)
		pos = copy_str_into_stream("data: {\"pop\":\"iad-01\",\"trace\":\"", pos)
		pos = append_hex_u32(u32(rng >> 32), pos)
		pos = copy_str_into_stream("\",\"status\":200,\"cache\":\"HIT\"}\n", pos)
		pos = copy_str_into_stream("data: {\"tls\":\"TLSv1.3\",\"alpn\":\"h3\",\"bytes\":16384,\"seq\":", pos)
		g_stream[pos] = u8('0' + (k / 10))
		g_stream[pos + 1] = u8('0' + (k % 10))
		pos += 2
		pos = copy_str_into_stream("}\r\n\r\n", pos)
	}
	return pos
}

@(export)
benchmark :: proc "c" () -> u64 {
	// Volatile load prevents LLVM from constant-folding the entire SSE corpus at -o:speed
	seed := intrinsics.volatile_load(&g_seed)
	total_len := build_sse_corpus(seed)

	// Reference parse in a single chunk
	sse_init(&g_parser)
	sse_feed(&g_parser, g_stream[:total_len])
	ref_hash := g_parser.hash
	ref_cnt := g_parser.dispatched_cnt
	if ref_cnt != 51 || g_parser.comment_cnt != 50 || g_parser.retry_ms != 1500 {
		return 0xDEAD0001
	}

	// Verify streaming chunk invariance across chunk sizes: 1, 3, 7, 17, 64 bytes
	chunk_sizes := [5]int{1, 3, 7, 17, 64}
	h := ref_hash
	for c := 0; c < 5; c += 1 {
		cs := chunk_sizes[c]
		sse_init(&g_parser)
		pos := 0
		for pos < total_len {
			end := pos + cs
			if end > total_len { end = total_len }
			sse_feed(&g_parser, g_stream[pos:end])
			pos = end
		}
		if g_parser.hash != ref_hash || g_parser.dispatched_cnt != ref_cnt {
			return 0xDEAD0010 + u64(c)
		}
		h = sse_hash_u64(h, g_parser.hash)
		h = sse_hash_u64(h, u64(g_parser.dispatched_cnt))
	}

	return h
}
