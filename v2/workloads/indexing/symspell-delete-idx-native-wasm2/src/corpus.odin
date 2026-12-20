package main

CORPUS_ROOTS := [24]string{
	"search", "index", "query", "parse", "graph", "merge",
	"split", "alloc", "cache", "hash", "block", "frame",
	"encode", "decode", "stream", "buffer", "socket", "thread",
	"vector", "matrix", "tensor", "filter", "window", "cursor",
}

CORPUS_PREFIXES := [6]string{
	"", "pre", "sub", "re", "un", "fast",
}

CORPUS_SUFFIXES := [5]string{
	"", "ed", "ing", "er", "s",
}

populate_corpus :: proc "contextless" (idx: ^SymSpellIndex) {
	// Combine prefixes x roots x suffixes cleanly up to ~640 unique dictionary words
	tmp: [32]u8
	freq_seed: u32 = 10000
	for p := 0; p < len(CORPUS_PREFIXES); p += 1 {
		for r := 0; r < len(CORPUS_ROOTS); r += 1 {
			for s := 0; s < len(CORPUS_SUFFIXES); s += 1 {
				if idx.num_words >= 640 do return
				ps := CORPUS_PREFIXES[p]
				rs := CORPUS_ROOTS[r]
				ss := CORPUS_SUFFIXES[s]
				n := 0
				for i := 0; i < len(ps); i += 1 { tmp[n] = ps[i]; n += 1 }
				for i := 0; i < len(rs); i += 1 { tmp[n] = rs[i]; n += 1 }
				for i := 0; i < len(ss); i += 1 { tmp[n] = ss[i]; n += 1 }
				// Deterministic Zipf-like frequency
				rank := u32(idx.num_words + 1)
				freq := freq_seed / rank + ((rank * 17) & 31)
				symspell_add_word(idx, tmp[:n], freq)
			}
		}
	}
}
