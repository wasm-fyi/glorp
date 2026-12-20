package main

fnv1a64_u32 :: proc "contextless" (h: u64, v: u32) -> u64 {
	acc := h
	for s: u32 = 0; s < 32; s += 8 {
		acc ~= u64((v >> s) & 0xFF)
		acc *= 1099511628211
	}
	return acc
}

verify_rfc9110_invariants :: proc "contextless" () -> bool {
	// RFC 9110 §12.5.1 canonical specificity example:
	accept_hdr := "text/*;q=0.3, text/html;q=0.7, text/html;level=1, text/html;level=2;q=0.4, */*;q=0.5"
	al := parse_accept_header(accept_hdr)

	q1, _ := match_media_candidate(&al, "text/html;level=1")
	q2, _ := match_media_candidate(&al, "text/html")
	q3, _ := match_media_candidate(&al, "text/plain")
	q4, _ := match_media_candidate(&al, "image/jpeg")
	q5, _ := match_media_candidate(&al, "text/html;level=2")
	q6, _ := match_media_candidate(&al, "text/html;level=3")

	if q1 != 1000 || q2 != 700 || q3 != 300 || q4 != 500 || q5 != 400 || q6 != 700 {
		return false
	}

	// q=0 exclusion check
	al2 := parse_accept_header("application/json, text/html;q=0, */*;q=0.8")
	qh, _ := match_media_candidate(&al2, "text/html")
	qj, _ := match_media_candidate(&al2, "application/json")
	if qh != 0 || qj != 1000 do return false

	// Accept-Encoding identity fallback & x-gzip alias
	el := parse_weighted_tokens("x-gzip;q=0.8, br;q=1.0")
	if match_encoding_candidate(&el, "gzip") != 800 do return false
	if match_encoding_candidate(&el, "br") != 1000 do return false
	if match_encoding_candidate(&el, "identity") != 1 do return false

	// Accept-Language prefix matching
	ll := parse_weighted_tokens("fr-CH, fr;q=0.9, en;q=0.8, de;q=0.7, *;q=0.5")
	ql_fr, _ := match_lang_candidate(&ll, "fr-CA")
	ql_en, _ := match_lang_candidate(&ll, "en-US")
	ql_ja, _ := match_lang_candidate(&ll, "ja-JP")
	if ql_fr != 900 || ql_en != 800 || ql_ja != 500 do return false

	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_rfc9110_invariants() do return 0xDEAD0001

	accept_profiles := [8]string{
		"text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,*/*;q=0.8",
		"application/json, application/problem+json;q=0.95, text/plain;q=0.5, */*;q=0.1",
		"image/avif,image/webp,image/png,image/svg+xml,*/*;q=0.5",
		"text/html;level=1, text/html;q=0.8, text/*;q=0.4, */*;q=0.2",
		"application/vnd.api+json;version=2, application/json;q=0.8",
		"text/plain;charset=utf-8;q=0.9, text/markdown;q=1.0, */*;q=0.1",
		"application/octet-stream, application/cbor;q=0.9, application/json;q=0.7",
		"text/html;q=0, application/xml;q=0, application/json;q=0.95",
	}

	enc_profiles := [6]string{
		"zstd, br;q=0.9, gzip;q=0.8, deflate;q=0.5",
		"gzip, deflate, br;q=0.95",
		"br;q=1.0, x-gzip;q=0.75, *;q=0.1",
		"gzip;q=0, br;q=0, *;q=0",
		"identity;q=1.0, gzip;q=0.5",
		"zstd;q=0.9, gzip;q=0.6",
	}

	lang_profiles := [6]string{
		"en-US,en;q=0.9,fr;q=0.7,*;q=0.3",
		"fr-FR,fr;q=0.9,en-GB;q=0.8,en;q=0.7",
		"de-DE,de;q=0.9,en;q=0.5",
		"ja-JP,ja;q=0.95,en-US;q=0.6,en;q=0.5",
		"es-419,es;q=0.9,pt-BR;q=0.8,*;q=0.2",
		"en-GB;q=1.0, en;q=0.8, fr;q=0.4",
	}

	api_media := [5]Candidate_Media{
		{"application/vnd.api+json;version=2", 1000},
		{"application/json", 950},
		{"text/html;level=1", 900},
		{"text/markdown", 850},
		{"text/plain;charset=utf-8", 700},
	}

	asset_media := [4]Candidate_Media{
		{"image/avif", 1000},
		{"image/webp", 920},
		{"image/svg+xml", 880},
		{"image/png", 800},
	}

	encodings := [4]Candidate_Encoding{
		{"zstd", 1000},
		{"br", 960},
		{"gzip", 880},
		{"identity", 500},
	}

	langs := [6]Candidate_Lang{
		{"en-US", 1000},
		{"en-GB", 950},
		{"fr-FR", 920},
		{"de-DE", 900},
		{"ja-JP", 900},
		{"es-ES", 880},
	}

	h: u64 = 14695981039346656037
	ok_200: u32 = 0
	not_406: u32 = 0

	for req: u32 = 0; req < 512; req += 1 {
		a_hdr := accept_profiles[req % 8]
		e_hdr := enc_profiles[(req * 3 + 1) % 6]
		l_hdr := lang_profiles[(req * 5 + 2) % 6]

		res: Negotiation_Result
		if (req & 1) == 0 {
			res = negotiate_request(a_hdr, e_hdr, l_hdr, api_media[:], encodings[:], langs[:])
		} else {
			res = negotiate_request(a_hdr, e_hdr, l_hdr, asset_media[:], encodings[:], langs[:])
		}

		if res.status_code == 200 {
			ok_200 += 1
		} else {
			not_406 += 1
		}

		packed := u32(res.status_code) |
			(u32(u16(res.media_idx + 2)) << 10) |
			(u32(u16(res.encoding_idx + 2)) << 15) |
			(u32(u16(res.lang_idx + 2)) << 20) |
			(u32(res.vary_mask) << 26)
		h = fnv1a64_u32(h, packed)
		h = fnv1a64_u32(h, u32(res.media_q) | (u32(res.enc_q) << 10) | (u32(res.lang_q) << 20))
	}

	h = fnv1a64_u32(h, ok_200)
	h = fnv1a64_u32(h, not_406)
	return h
}
