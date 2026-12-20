package main

import "sort"

const MaxLexiconWords = 2400

type WordItem struct {
	Data [MaxWordLen]uint8
	Len  uint8
}

type LexiconSlice struct {
	Items *[MaxLexiconWords]WordItem
	Count int
}

func (s LexiconSlice) Len() int { return s.Count }

func (s LexiconSlice) Swap(i, j int) {
	s.Items[i], s.Items[j] = s.Items[j], s.Items[i]
}

func (s LexiconSlice) Less(i, j int) bool {
	a := &s.Items[i]
	b := &s.Items[j]
	n := int(a.Len)
	if int(b.Len) < n {
		n = int(b.Len)
	}
	for k := 0; k < n; k++ {
		if a.Data[k] != b.Data[k] {
			return a.Data[k] < b.Data[k]
		}
	}
	return a.Len < b.Len
}

var (
	gDawg  DAWG
	gWords [MaxLexiconWords]WordItem
	gLex   LexiconSlice
)

var (
	prefixes = [10]string{"", "un", "re", "pre", "sub", "inter", "over", "auto", "hyper", "micro"}
	stems    = [24]string{
		"index", "graph", "trie", "automaton", "token", "parse", "search", "match",
		"cache", "merge", "split", "query", "order", "radix", "hash", "block",
		"tuple", "range", "delta", "codec", "frame", "stack", "state", "table",
	}
	suffixes = [10]string{"", "s", "ed", "er", "ing", "able", "tion", "ize", "ment", "ness"}
)

func buildWord(dst *[MaxWordLen]uint8, p, m, s int) uint8 {
	pos := 0
	for _, src := range [3]string{prefixes[p], stems[m], suffixes[s]} {
		for i := 0; i < len(src); i++ {
			dst[pos] = src[i]
			pos++
		}
	}
	return uint8(pos)
}

func equalWords(a, b *WordItem) bool {
	if a.Len != b.Len {
		return false
	}
	for i := uint8(0); i < a.Len; i++ {
		if a.Data[i] != b.Data[i] {
			return false
		}
	}
	return true
}

func xorshift32(s *uint32) uint32 {
	x := *s
	x ^= x << 13
	x ^= x >> 17
	x ^= x << 5
	*s = x
	return x
}

func fnv64(h, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

//go:wasmexport benchmark
func benchmark() uint64 {
	gDawg.Reset()

	n := 0
	for p := 0; p < len(prefixes); p++ {
		for m := 0; m < len(stems); m++ {
			for s := 0; s < len(suffixes); s++ {
				if n >= MaxLexiconWords {
					break
				}
				gWords[n].Len = buildWord(&gWords[n].Data, p, m, s)
				n++
			}
		}
	}

	gLex.Items = &gWords
	gLex.Count = n
	sort.Sort(&gLex)

	// Deduplicate sorted lexicon in-place
	unique := 0
	for i := 0; i < n; i++ {
		if unique == 0 || !equalWords(&gWords[i], &gWords[unique-1]) {
			gWords[unique] = gWords[i]
			unique++
		}
	}

	lexHash := uint64(14695981039346656037)
	for i := 0; i < unique; i++ {
		w := gWords[i].Data[:gWords[i].Len]
		gDawg.AddSortedWord(w)
		for j := 0; j < len(w); j++ {
			lexHash = (lexHash ^ uint64(w[j])) * 1099511628211
		}
		lexHash = (lexHash ^ 0xFF) * 1099511628211
	}
	gDawg.Finish()

	// Verify exact acceptance for all lexicon words
	for i := 0; i < unique; i++ {
		if !gDawg.Contains(gWords[i].Data[:gWords[i].Len]) {
			return 0xDEAD0001
		}
	}

	// Verify exact DFS enumeration matches lexicon count & hash
	enumCount, enumHash := gDawg.EnumerateHash()
	if int(enumCount) != unique || enumHash != lexHash {
		return 0xDEAD0002
	}

	// Probe negative/mutated queries and cross-check with binary search
	rng := uint32(0xDA06_2026)
	var probe [MaxWordLen]uint8
	falseNegCheck := uint64(0)
	negAccepted := uint64(0)
	for q := 0; q < 800; q++ {
		idx := int(xorshift32(&rng) % uint32(unique))
		item := gWords[idx]
		pos := int(xorshift32(&rng) % uint32(item.Len))
		for k := uint8(0); k < item.Len; k++ {
			probe[k] = item.Data[k]
		}
		probe[pos] = uint8('a' + (xorshift32(&rng) % 26))
		plen := int(item.Len)

		inDawg := gDawg.Contains(probe[:plen])
		// Cross-check against binary search on sorted lexicon
		lo, hi := 0, unique
		for lo < hi {
			mid := lo + ((hi - lo) >> 1)
			a := &gWords[mid]
			m := int(a.Len)
			if plen < m {
				m = plen
			}
			cmp := 0
			for k := 0; k < m; k++ {
				if a.Data[k] != probe[k] {
					if a.Data[k] < probe[k] {
						cmp = -1
					} else {
						cmp = 1
					}
					break
				}
			}
			if cmp == 0 {
				if int(a.Len) < plen {
					cmp = -1
				} else if int(a.Len) > plen {
					cmp = 1
				}
			}
			if cmp < 0 {
				lo = mid + 1
			} else {
				hi = mid
			}
		}
		foundIdx := lo
		inLex := foundIdx < unique && int(gWords[foundIdx].Len) == plen
		if inLex {
			for k := 0; k < plen; k++ {
				if gWords[foundIdx].Data[k] != probe[k] {
					inLex = false
					break
				}
			}
		}
		if inDawg != inLex {
			return 0xDEAD0003
		}
		if inDawg {
			negAccepted++
		} else {
			falseNegCheck++
		}
	}

	h := uint64(14695981039346656037)
	h = fnv64(h, enumHash)
	h = fnv64(h, uint64(gDawg.StateCount))
	h = fnv64(h, uint64(gDawg.EdgeCount))
	h = fnv64(h, uint64(gDawg.TrieNodesBuilt))
	h = fnv64(h, uint64(gDawg.ReusedStates))
	h = fnv64(h, negAccepted)
	h = fnv64(h, falseNegCheck)
	return h
}

func main() {}
