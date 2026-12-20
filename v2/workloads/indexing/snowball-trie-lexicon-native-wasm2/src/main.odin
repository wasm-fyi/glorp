package main

import "base:intrinsics"

g_stop: StopwordFilter
g_trie: PrefixTrie

CORPUS_TEXT ::
	"the quick brown search engine indexes every document in the corpus and filters out the most common stopwords " +
	"from all queries while maintaining an autocomplete prefix trie with exact frequency weights for binary search " +
	"bloom filter btree compression database execution hash table index join kernel lexicon lookup memory node " +
	"optimizer parser query radix range red black interval segment tree splay skip list simhash snowball stemmer " +
	"trie traversal vectorization wasm runtime allocation arena benchmark compiler deterministic engine fingerprint " +
	"graph heuristic inline jit key lookup matching multi pattern normalization offset partition prefix pruning " +
	"quantization ranking rebalance relocation retrieval routing sampling scanning scheduling schema scoring " +
	"selection serialization sharding signature slice sorting splitting storage streaming substring suffix summary " +
	"symbol table token tokenizer topk transform tree union validation verification weight window worker zero"

fnv64 :: #force_inline proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

splitmix64 :: #force_inline proc "contextless" (s: ^u64) -> u64 {
	s^ += 0x9e3779b97f4a7c15
	z := s^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

ingest_text :: proc "contextless" (
	sf: ^StopwordFilter,
	t: ^PrefixTrie,
	text: string,
	base_weight: u32,
	filtered_out: ^u64,
	indexed_out: ^u64,
) {
	tb := transmute([]u8)text
	tok: [MAX_WORD_LEN]u8
	tlen := 0
	for i in 0 ..= len(tb) {
		ch: u8 = i < len(tb) ? tb[i] : ' '
		if ch >= 'A' && ch <= 'Z' {
			ch = ch + ('a' - 'A')
		}
		if ch >= 'a' && ch <= 'z' {
			if tlen < MAX_WORD_LEN {
				tok[tlen] = ch
				tlen += 1
			}
		} else if tlen > 0 {
			slice := tok[:tlen]
			if is_stopword(sf, slice) {
				filtered_out^ += 1
			} else {
				if trie_insert(t, slice, base_weight) {
					indexed_out^ += 1
				}
			}
			tlen = 0
		}
	}
}

@(export)
benchmark :: proc "c" () -> u64 {
	stopword_init(&g_stop)
	trie_init(&g_trie)

	filtered_cnt: u64 = 0
	indexed_cnt: u64 = 0

	// 1. Ingest base corpus
	ingest_text(&g_stop, &g_trie, CORPUS_TEXT, 5, &filtered_cnt, &indexed_cnt)

	// 2. Synthesize realistic weighted query log (Zipf-like repetition + compound suffixes + stopwords)
	vocab := [36]string{
		"search", "segment", "splay", "skiplist", "simhash", "snowball", "stopword", "stemmer",
		"stream", "storage", "sorting", "scan", "radix", "range", "ranking", "rabin",
		"prefix", "pruning", "partition", "parser", "bloom", "btree", "binary", "bucket",
		"index", "interval", "inline", "insert", "trie", "traversal", "token", "topk",
		"the", "and", "for", "with",
	}
	suffixes := [6]string{"", "er", "ing", "ed", "s", "tree"}

	rng: u64 = 0xDEADBEEF13579BDF
	syn_buf: [MAX_WORD_LEN]u8
	for step in 0 ..< 1800 {
		z := splitmix64(&rng)
		// Skew towards earlier entries for realistic frequency spread
		v_idx := int((z % 36) * (z % 36) / 36)
		base := transmute([]u8)vocab[v_idx]
		wlen := 0
		for b in base {
			if wlen < MAX_WORD_LEN {
				syn_buf[wlen] = b
				wlen += 1
			}
		}
		if v_idx < 32 && (step & 3) == 0 {
			suf := transmute([]u8)suffixes[int((z >> 16) % 6)]
			for b in suf {
				if wlen < MAX_WORD_LEN {
					syn_buf[wlen] = b
					wlen += 1
				}
			}
		}
		w := syn_buf[:wlen]
		if is_stopword(&g_stop, w) {
			filtered_cnt += 1
		} else {
			weight := u32(1 + ((z >> 24) & 7))
			if trie_insert(&g_trie, w, weight) {
				indexed_cnt += 1
			}
		}
	}

	if filtered_cnt == 0 || indexed_cnt == 0 || g_trie.unique_terms < 50 {
		intrinsics.trap()
	}

	// Verify stopwords are absent from the trie
	stop_probes := [6]string{"the", "and", "for", "with", "from", "into"}
	chk_out: [4]Completion
	for sp in stop_probes {
		n := trie_autocomplete(&g_trie, sp, 4, chk_out[:])
		for i in 0 ..< n {
			if chk_out[i].len == u8(len(sp)) {
				match := true
				spb := transmute([]u8)sp
				for j in 0 ..< len(spb) {
					if chk_out[i].word[j] != spb[j] {
						match = false
						break
					}
				}
				if match {
					intrinsics.trap()
				}
			}
		}
	}

	// 3. Run top-K prefix autocomplete queries and verify bounded branch-and-bound matches exhaustive DFS
	prefixes := [20]string{
		"s", "se", "st", "sp", "si",
		"r", "ra", "p", "pr", "pa",
		"b", "in", "tr", "to", "a",
		"c", "d", "f", "m", "v",
	}

	h: u64 = 14695981039346656037
	got_out: [MAX_TOP_K]Completion
	ref_out: [MAX_TOP_K]Completion

	for k_pass in 0 ..< 2 {
		k := k_pass == 0 ? 5 : 10
		for p in prefixes {
			gn := trie_autocomplete(&g_trie, p, k, got_out[:])
			rn := trie_autocomplete_exact(&g_trie, p, k, ref_out[:])
			if gn != rn {
				intrinsics.trap()
			}
			for i in 0 ..< gn {
				if got_out[i].freq != ref_out[i].freq || got_out[i].len != ref_out[i].len {
					intrinsics.trap()
				}
				wh: u64 = 14695981039346656037
				for j in 0 ..< int(got_out[i].len) {
					if got_out[i].word[j] != ref_out[i].word[j] {
						intrinsics.trap()
					}
					wh = fnv64(wh, u64(got_out[i].word[j]))
				}
				h = fnv64(h, wh)
				h = fnv64(h, u64(got_out[i].freq))
			}
			h = fnv64(h, u64(gn))
		}
	}

	h = fnv64(h, filtered_cnt)
	h = fnv64(h, indexed_cnt)
	h = fnv64(h, u64(g_trie.unique_terms))
	h = fnv64(h, g_trie.total_postings)
	h = fnv64(h, g_trie.nodes_visited)
	h = fnv64(h, g_trie.pruned_branches)
	return h
}
