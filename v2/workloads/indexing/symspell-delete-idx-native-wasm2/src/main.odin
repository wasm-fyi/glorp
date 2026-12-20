package main

g_idx: SymSpellIndex

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

fnv1a64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h ~ v
	return acc * 1099511628211
}

str_bytes :: proc "contextless" (s: string) -> []u8 {
	return transmute([]u8)s
}

verify_kat :: proc "contextless" () -> bool {
	symspell_init(&g_idx, 2)

	symspell_add_word(&g_idx, str_bytes("algorithm"), 500)
	symspell_add_word(&g_idx, str_bytes("logarithm"), 300)
	symspell_add_word(&g_idx, str_bytes("symmetric"), 450)
	symspell_add_word(&g_idx, str_bytes("symmetry"), 200)
	symspell_add_word(&g_idx, str_bytes("approximate"), 400)
	symspell_add_word(&g_idx, str_bytes("spelling"), 350)

	res: [8]SuggestItem

	// Exact match -> dist 0, word_id 0 ("algorithm")
	n := symspell_lookup(&g_idx, str_bytes("algorithm"), 2, res[:])
	if n < 1 || res[0].word_id != 0 || res[0].dist != 0 do return false

	// 1-edit deletion ("algorthm") -> dist 1, "algorithm"
	n = symspell_lookup(&g_idx, str_bytes("algorthm"), 2, res[:])
	if n < 1 || res[0].word_id != 0 || res[0].dist != 1 do return false

	// 1-edit insertion ("algoritthm") -> dist 1, "algorithm"
	n = symspell_lookup(&g_idx, str_bytes("algoritthm"), 2, res[:])
	if n < 1 || res[0].word_id != 0 || res[0].dist != 1 do return false

	// 1-edit transposition ("algorihtm") -> dist 1, "algorithm"
	n = symspell_lookup(&g_idx, str_bytes("algorihtm"), 2, res[:])
	if n < 1 || res[0].word_id != 0 || res[0].dist != 1 do return false

	// 2-edit query ("algrthm") -> dist 2, "algorithm"
	n = symspell_lookup(&g_idx, str_bytes("algrthm"), 2, res[:])
	if n < 1 || res[0].word_id != 0 || res[0].dist != 2 do return false

	// 3+ edit miss ("zzzzzz") -> 0 results
	n = symspell_lookup(&g_idx, str_bytes("zzzzzz"), 2, res[:])
	if n != 0 do return false

	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_kat() do return 0xDEAD0001

	symspell_init(&g_idx, 2)
	populate_corpus(&g_idx)

	acc: u64 = 14695981039346656037
	acc = fnv1a64(acc, u64(g_idx.num_words))
	acc = fnv1a64(acc, u64(g_idx.num_variants))
	acc = fnv1a64(acc, u64(g_idx.num_postings))

	rng: u64 = 0x2026121859457E11
	qbuf: [32]u8
	res: [8]SuggestItem

	for q := 0; q < 500; q += 1 {
		r := splitmix64(&rng)
		wid := int(r % u64(g_idx.num_words))
		w := g_idx.words[wid]
		qlen := int(w.len)
		for i := 0; i < qlen; i += 1 {
			qbuf[i] = g_idx.word_buf[w.off + u32(i)]
		}

		// Inject deterministic realistic typos: 0=exact, 1=del, 2=ins, 3=sub, 4=transpose, 5=2-edit
		kind := (q % 6)
		if kind == 1 && qlen > 2 {
			pos := int((r >> 12) % u64(qlen))
			for i := pos; i + 1 < qlen; i += 1 do qbuf[i] = qbuf[i + 1]
			qlen -= 1
		} else if kind == 2 && qlen < 30 {
			pos := int((r >> 12) % u64(qlen + 1))
			for i := qlen; i > pos; i -= 1 do qbuf[i] = qbuf[i - 1]
			qbuf[pos] = u8('a' + ((r >> 20) % 26))
			qlen += 1
		} else if kind == 3 {
			pos := int((r >> 12) % u64(qlen))
			qbuf[pos] = u8('a' + ((u64(qbuf[pos] - 'a') + 7) % 26))
		} else if kind == 4 && qlen >= 2 {
			pos := int((r >> 12) % u64(qlen - 1))
			tmp := qbuf[pos]
			qbuf[pos] = qbuf[pos + 1]
			qbuf[pos + 1] = tmp
		} else if kind == 5 && qlen > 3 {
			p1 := int((r >> 12) % u64(qlen))
			qbuf[p1] = u8('a' + ((u64(qbuf[p1] - 'a') + 3) % 26))
			p2 := int((r >> 20) % u64(qlen))
			for i := p2; i + 1 < qlen; i += 1 do qbuf[i] = qbuf[i + 1]
			qlen -= 1
		}

		max_d := 1 if (q & 3) == 0 else 2
		n := symspell_lookup(&g_idx, qbuf[:qlen], max_d, res[:])
		acc = fnv1a64(acc, u64(n))
		for i := 0; i < n; i += 1 {
			packed := (u64(res[i].word_id) << 40) | (u64(res[i].dist) << 32) | u64(res[i].freq)
			acc = fnv1a64(acc, packed)
		}
	}

	return acc
}
