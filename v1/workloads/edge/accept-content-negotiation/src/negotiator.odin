package main

// Score a single candidate media type (parsed as a 1-element Media_List) against client Accept ranges.
// Returns (matched_q_milli, specificity_score).
match_media_candidate :: proc "contextless" (accept: ^Media_List, cand_mime: string) -> (u16, u32) {
	if accept.count == 0 {
		// RFC 9110 §12.5.1: missing Accept header implies */* with q=1.0
		return 1000, 1
	}

	cand_list := parse_accept_header(cand_mime)
	if cand_list.count == 0 do return 0, 0
	cand := cand_list.items[0]

	best_spec: u32 = 0
	best_q: u16 = 0
	matched := false

	for i := 0; i < int(accept.count); i += 1 {
		rng := accept.items[i]
		rng_is_wild_type := slice_eq_lit_ci(accept.src, rng.type_s, "*")
		rng_is_wild_sub := slice_eq_lit_ci(accept.src, rng.subtype_s, "*")

		spec: u32 = 0
		if rng_is_wild_type && rng_is_wild_sub {
			spec = 100
		} else if !rng_is_wild_type && rng_is_wild_sub {
			if !slice_eq_ci(accept.src, rng.type_s, cand_mime, cand.type_s) do continue
			spec = 200
		} else if !rng_is_wild_type && !rng_is_wild_sub {
			if !slice_eq_ci(accept.src, rng.type_s, cand_mime, cand.type_s) do continue
			if !slice_eq_ci(accept.src, rng.subtype_s, cand_mime, cand.subtype_s) do continue
			spec = 300
		} else {
			// Invalid */subtype
			continue
		}

		// All parameters present in the client range must match candidate parameters
		params_ok := true
		for p := 0; p < int(rng.param_count); p += 1 {
			rp := rng.params[p]
			found := false
			for cp := 0; cp < int(cand.param_count); cp += 1 {
				cpar := cand.params[cp]
				if slice_eq_ci(accept.src, rp.key, cand_mime, cpar.key) &&
				   slice_eq_ci(accept.src, rp.val, cand_mime, cpar.val) {
					found = true
					break
				}
			}
			if !found {
				params_ok = false
				break
			}
		}
		if !params_ok do continue

		spec += u32(rng.param_count) * 16
		if !matched || spec > best_spec || (spec == best_spec && rng.q_milli > best_q) {
			matched = true
			best_spec = spec
			best_q = rng.q_milli
		}
	}

	if !matched do return 0, 0
	return best_q, best_spec
}

select_media :: proc "contextless" (accept: ^Media_List, cands: []Candidate_Media) -> (i16, u16) {
	best_idx: i16 = -1
	best_combined: u32 = 0
	best_q: u16 = 0
	best_spec: u32 = 0

	for i := 0; i < len(cands); i += 1 {
		q, spec := match_media_candidate(accept, cands[i].mime)
		if q == 0 do continue
		combined := u32(q) * u32(cands[i].q_server)
		if best_idx < 0 || combined > best_combined || (combined == best_combined && spec > best_spec) {
			best_idx = i16(i)
			best_combined = combined
			best_q = q
			best_spec = spec
		}
	}
	return best_idx, best_q
}

canonical_coding_eq :: proc "contextless" (a_str: string, a: Slice, b_lit: string) -> bool {
	if slice_eq_lit_ci(a_str, a, b_lit) do return true
	if b_lit == "gzip" && slice_eq_lit_ci(a_str, a, "x-gzip") do return true
	if b_lit == "compress" && slice_eq_lit_ci(a_str, a, "x-compress") do return true
	return false
}

match_encoding_candidate :: proc "contextless" (enc: ^Token_List, coding: string) -> u16 {
	if enc.count == 0 {
		return coding == "identity" ? 1000 : 500
	}

	wild_found := false
	wild_q: u16 = 0
	exact_found := false
	exact_q: u16 = 0

	for i := 0; i < int(enc.count); i += 1 {
		it := enc.items[i]
		if slice_eq_lit_ci(enc.src, it.token, "*") {
			if !wild_found || it.q_milli > wild_q {
				wild_found = true
				wild_q = it.q_milli
			}
		} else if canonical_coding_eq(enc.src, it.token, coding) {
			if !exact_found || it.q_milli > exact_q {
				exact_found = true
				exact_q = it.q_milli
			}
		}
	}

	if exact_found do return exact_q
	if wild_found do return wild_q
	// RFC 9110 §12.5.3: identity is acceptable unless explicitly excluded (identity;q=0 or *;q=0)
	if coding == "identity" do return 1
	return 0
}

select_encoding :: proc "contextless" (enc: ^Token_List, cands: []Candidate_Encoding) -> (i16, u16) {
	best_idx: i16 = -1
	best_score: u32 = 0
	best_q: u16 = 0

	for i := 0; i < len(cands); i += 1 {
		q := match_encoding_candidate(enc, cands[i].coding)
		if q == 0 do continue
		score := u32(q) * u32(cands[i].q_server)
		if best_idx < 0 || score > best_score {
			best_idx = i16(i)
			best_score = score
			best_q = q
		}
	}
	return best_idx, best_q
}

// RFC 4647 Basic Filtering language prefix match
lang_range_matches :: proc "contextless" (hdr: string, rng: Slice, tag: string) -> (bool, u16) {
	if slice_eq_lit_ci(hdr, rng, "*") do return true, 1
	rlen := int(rng.len)
	tlen := len(tag)
	if rlen == 0 || rlen > tlen do return false, 0

	ro := int(rng.off)
	for i := 0; i < rlen; i += 1 {
		if to_lower_ascii(hdr[ro + i]) != to_lower_ascii(tag[i]) {
			return false, 0
		}
	}
	if rlen == tlen || tag[rlen] == '-' {
		return true, u16(rlen) + 10
	}
	return false, 0
}

match_lang_candidate :: proc "contextless" (langs: ^Token_List, tag: string) -> (u16, u16) {
	if langs.count == 0 do return 1000, 1
	best_spec: u16 = 0
	best_q: u16 = 0
	matched := false

	for i := 0; i < int(langs.count); i += 1 {
		it := langs.items[i]
		ok, spec := lang_range_matches(langs.src, it.token, tag)
		if !ok do continue
		if !matched || spec > best_spec || (spec == best_spec && it.q_milli > best_q) {
			matched = true
			best_spec = spec
			best_q = it.q_milli
		}
	}
	if !matched do return 0, 0
	return best_q, best_spec
}

select_language :: proc "contextless" (langs: ^Token_List, cands: []Candidate_Lang) -> (i16, u16) {
	best_idx: i16 = -1
	best_score: u32 = 0
	best_q: u16 = 0
	best_spec: u16 = 0

	for i := 0; i < len(cands); i += 1 {
		q, spec := match_lang_candidate(langs, cands[i].tag)
		if q == 0 do continue
		score := u32(q) * u32(cands[i].q_server)
		if best_idx < 0 || score > best_score || (score == best_score && spec > best_spec) {
			best_idx = i16(i)
			best_score = score
			best_q = q
			best_spec = spec
		}
	}
	return best_idx, best_q
}

negotiate_request :: proc "contextless" (
	accept_hdr: string,
	enc_hdr: string,
	lang_hdr: string,
	media_cands: []Candidate_Media,
	enc_cands: []Candidate_Encoding,
	lang_cands: []Candidate_Lang,
) -> Negotiation_Result {
	accept_list := parse_accept_header(accept_hdr)
	enc_list := parse_weighted_tokens(enc_hdr)
	lang_list := parse_weighted_tokens(lang_hdr)

	m_idx, m_q := select_media(&accept_list, media_cands)
	e_idx, e_q := select_encoding(&enc_list, enc_cands)
	l_idx, l_q := select_language(&lang_list, lang_cands)

	vary: u8 = 0
	if len(media_cands) > 1 do vary |= 1
	if len(enc_cands) > 1 do vary |= 2
	if len(lang_cands) > 1 do vary |= 4

	status: u16 = 200
	if m_idx < 0 || e_idx < 0 || l_idx < 0 {
		status = 406
	}

	return Negotiation_Result{
		status_code  = status,
		media_idx    = m_idx,
		encoding_idx = e_idx,
		lang_idx     = l_idx,
		media_q      = m_q,
		enc_q        = e_q,
		lang_q       = l_q,
		vary_mask    = vary,
	}
}
