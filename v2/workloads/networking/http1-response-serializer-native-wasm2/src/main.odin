package main

fnv1a64_mix :: proc "contextless" (h: u64, data: []u8) -> u64 {
	acc := h
	for b in data {
		acc ~= u64(b)
		acc *= 0x100000001b3
	}
	return acc
}

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 0x100000001b3
}

g_resp: Serialized_Response
g_body: [512]u8

@(export)
benchmark :: proc "c" () -> u64 {
	checksum: u64 = 0xcbf29ce484222325

	hdr_json := [6]Raw_Header{
		{"content-type", "application/json; charset=utf-8"},
		{"x-request-id", "req-001"},
		{"CACHE-CONTROL", "max-age=60, public"},
		{"connection", "keep-alive, x-hop-debug, x-internal-trace"},
		{"x-hop-debug", "node-7"},
		{"transfer-encoding", "chunked"},
	}
	hdr_created := [5]Raw_Header{
		{"LOCATION", "/v1/items/99"},
		{"set-cookie", "sid=abc; HttpOnly; Secure"},
		{"SET-COOKIE", "prefs=dark; Path=/"},
		{"content-length", "99999"},
		{"x-internal-trace", "secret"},
	}
	hdr_nocontent := [3]Raw_Header{
		{"x-rate-limit-remaining", "42"},
		{"etag", "\"v42\""},
		{"connection", "close"},
	}
	hdr_bad_crlf := [2]Raw_Header{
		{"x-user", "alice\r\nSet-Cookie: admin=1"},
		{"content-type", "text/plain"},
	}

	for round in 0..<240 {
		blen := 32 + ((round * 29) % 380)
		for i in 0..<blen {
			g_body[i] = u8('a' + ((i + round) % 26))
		}

		kind := round & 3
		err: Serialize_Error = .Ok
		switch kind {
		case 0:
			err = serialize_http1_response(200, hdr_json[:], g_body[:blen], false, true, &g_resp)
		case 1:
			err = serialize_http1_response(201, hdr_created[:], g_body[:blen], false, true, &g_resp)
		case 2:
			err = serialize_http1_response(204, hdr_nocontent[:], g_body[:blen], false, true, &g_resp)
		case 3:
			err = serialize_http1_response(200, hdr_json[:], g_body[:blen], true, false, &g_resp)
		}
		if err != .Ok do return 0

		checksum = fnv1a64_mix(checksum, g_resp.buf[:g_resp.len])
		checksum = fnv1a64_u64(checksum, u64(g_resp.status_line_len))
		checksum = fnv1a64_u64(checksum, u64(g_resp.body_off))
		checksum = fnv1a64_u64(checksum, u64(g_resp.body_len))

		for h_i in 0..<int(g_resp.header_count) {
			sp := g_resp.headers[h_i]
			checksum = fnv1a64_mix(checksum, g_resp.buf[sp.name_off : sp.name_off + sp.name_len])
			checksum = fnv1a64_mix(checksum, g_resp.buf[sp.val_off : sp.val_off + sp.val_len])
		}

		if (round & 15) == 0 {
			berr := serialize_http1_response(200, hdr_bad_crlf[:], g_body[:16], false, true, &g_resp)
			if berr != .Invalid_Header_Value do return 0
			checksum = fnv1a64_u64(checksum, u64(berr))
		}
	}

	return checksum
}
