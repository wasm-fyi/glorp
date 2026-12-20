package main

// Build deterministic paragraph streams with varied word lengths, punctuation glue, and hyphenation points
build_procedural_paragraph :: proc "contextless" (s: ^ItemStream, seed: u64, n_words: u32) {
	stream_reset(s)
	rng := seed

	next_rand :: proc "contextless" (st: ^u64) -> u64 {
		st^ += 0x9e3779b97f4a7c15
		z := st^
		z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
		z = (z ~ (z >> 27)) * 0x94d049bb133111eb
		return z ~ (z >> 31)
	}

	space_w := 5.0
	space_stretch := 2.5
	space_shrink := 1.67
	hyphen_w := 4.5

	for w: u32 = 0; w < n_words; w += 1 {
		word_len := 18.0 + f64(next_rand(&rng) % 46)
		// Long words (> 42px) get an optional discretionary hyphenation split
		if word_len > 42.0 {
			part1 := word_len * 0.48
			part2 := word_len - part1
			stream_push_box(s, part1)
			stream_push_penalty(s, hyphen_w, 50.0, true)
			stream_push_box(s, part2)
		} else {
			stream_push_box(s, word_len)
		}

		if w + 1 < n_words {
			punct := next_rand(&rng) % 10
			if punct == 0 {
				// Sentence boundary: slightly wider stretch, tighter shrink
				stream_push_glue(s, space_w * 1.25, space_stretch * 1.6, space_shrink * 0.6)
			} else if punct == 1 {
				// Comma / clause boundary
				stream_push_glue(s, space_w * 1.08, space_stretch * 1.25, space_shrink * 0.85)
			} else {
				stream_push_glue(s, space_w, space_stretch, space_shrink)
			}
		}
	}

	stream_finish_paragraph(s)
}

// Classic non-uniform paragraph where greedy leaves an ugly loose line that Knuth-Plass balances
build_golden_tricky_paragraph :: proc "contextless" (s: ^ItemStream) {
	stream_reset(s)
	// Word widths crafted so greedy fills line 1 tightly and leaves line 2 very loose,
	// while DP breaks earlier on line 1 for balanced fitness classes and lower demerit.
	widths := [14]f64{
		36.0, 40.0, 38.0, 42.0, 32.0,
		78.0, 28.0, 34.0, 46.0, 30.0,
		62.0, 36.0, 40.0, 28.0,
	}
	for i in 0 ..< len(widths) {
		stream_push_box(s, widths[i])
		if i + 1 < len(widths) {
			stream_push_glue(s, 6.0, 4.0, 2.0)
		}
	}
	stream_finish_paragraph(s)
}
