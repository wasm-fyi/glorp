package main

g_list: Link_List

fnv1a64_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	x := h
	w := v
	for i := 0; i < 8; i += 1 {
		x ~= w & 0xFF
		x *= 1099511628211
		w >>= 8
	}
	return x
}

fnv1a64_bytes :: proc "contextless" (h_in: u64, data: []u8) -> u64 {
	h := h_in
	for i := 0; i < len(data); i += 1 {
		h ~= u64(data[i])
		h *= 1099511628211
	}
	return h
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 14695981039346656037

	// Corpus of realistic CDN/edge Link headers (including quoted commas, missing crossorigin on font, preconnect, modulepreload, nopush)
	hdr1 := "</assets/app.8f21.css>; rel=\"preload stylesheet\"; as=style; fetchpriority=high, </fonts/inter-var.woff2>; rel=preload; as=font; type=\"font/woff2\"; crossorigin, </fonts/broken-no-cors.woff2>; rel=preload; as=font, <https://api.cdn.example>; rel=preconnect; crossorigin=use-credentials, </js/chunk-main.mjs>; rel=modulepreload; integrity=\"sha384-abc123\"; fetchpriority=high, </images/hero,2x.webp>; rel=preload; as=image; media=\"(min-width: 800px)\"; fetchpriority=low; nopush, </api/bootstrap.json>; rel=preload; as=fetch; crossorigin=anonymous"

	hdr2 := "<https://static.glorp.edge>; rel=\"dns-prefetch preconnect\", </styles/critical.css>; rel=PRELOAD; AS=\"STYLE\"; FetchPriority=HIGH, </scripts/telemetry.js>; rel=preload; as=script; fetchpriority=low, </data/no-cors-fetch.json>; rel=preload; as=fetch, </next-page>; rel=prefetch; as=document, </workers/sw-sync.js>; rel=preload; as=worker; crossorigin"

	hdr3 := "</v2/theme,dark.css>; rel=preload; as=style; media=\"screen, print\"; fetchpriority=high, </v2/icons.woff2>; rel=preload; as=font; crossorigin=\"anonymous\", </v2/invalid-as.bin>; rel=preload; as=bogus, <https://auth.glorp.edge>; rel=preconnect, </v2/bundle.js>; rel=preload; as=script; nopush; fetchpriority=high"

	headers := [3]string{hdr1, hdr2, hdr3}

	for round := 0; round < 40; round += 1 {
		for k := 0; k < 3; k += 1 {
			raw := transmute([]u8)headers[k]
			parse_link_header(raw, &g_list)
			emit_early_hints(raw, &g_list)

			// Sanity invariants:
			// hdr1 has 7 entries, 6 valid for 103 (broken font without crossorigin rejected)
			if k == 0 && (g_list.count != 7 || g_list.hint_n != 6) {
				return 0xDEAD0001
			}
			// hdr2 has 6 entries, 4 valid for 103 (no-cors fetch & rel=prefetch rejected)
			if k == 1 && (g_list.count != 6 || g_list.hint_n != 4) {
				return 0xDEAD0002
			}
			// hdr3 has 5 entries, 4 valid for 103 (as=bogus rejected)
			if k == 2 && (g_list.count != 5 || g_list.hint_n != 4) {
				return 0xDEAD0003
			}

			h = fnv1a64_u64(h, u64(g_list.count))
			h = fnv1a64_u64(h, u64(g_list.hint_n))
			for idx := 0; idx < g_list.hint_n; idx += 1 {
				e := &g_list.entries[g_list.sorted[idx]]
				h = fnv1a64_u64(h, u64(e.hint_score))
				h = fnv1a64_u64(h, u64(e.as_kind))
				h = fnv1a64_u64(h, u64(e.crossorigin))
			}
			h = fnv1a64_bytes(h, g_list.out_buf[:g_list.out_len])
		}
	}

	return h
}
