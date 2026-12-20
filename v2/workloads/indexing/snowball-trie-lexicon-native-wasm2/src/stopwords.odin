package main

STOPWORD_TABLE_CAP :: 256 // power of two

StopwordSlot :: struct {
	hash: u32,
	word: string,
	used: bool,
}

StopwordFilter :: struct {
	slots: [STOPWORD_TABLE_CAP]StopwordSlot,
	count: u32,
}

hash_ascii_lower :: #force_inline proc "contextless" (s: []u8) -> u32 {
	h: u32 = 2166136261
	for b in s {
		h = (h ~ u32(b)) * 16777619
	}
	return h
}

bytes_eq_str :: proc "contextless" (a: []u8, b: string) -> bool {
	if len(a) != len(b) {
		return false
	}
	bb := transmute([]u8)b
	for i in 0 ..< len(a) {
		if a[i] != bb[i] {
			return false
		}
	}
	return true
}

stopword_insert :: proc "contextless" (sf: ^StopwordFilter, w: string) {
	wb := transmute([]u8)w
	h := hash_ascii_lower(wb)
	idx := int(h & (STOPWORD_TABLE_CAP - 1))
	for _ in 0 ..< STOPWORD_TABLE_CAP {
		if !sf.slots[idx].used {
			sf.slots[idx] = StopwordSlot{hash = h, word = w, used = true}
			sf.count += 1
			return
		}
		if sf.slots[idx].hash == h && bytes_eq_str(wb, sf.slots[idx].word) {
			return
		}
		idx = (idx + 1) & (STOPWORD_TABLE_CAP - 1)
	}
}

stopword_init :: proc "contextless" (sf: ^StopwordFilter) {
	sf.count = 0
	for i in 0 ..< STOPWORD_TABLE_CAP {
		sf.slots[i].used = false
	}

	// Snowball English stopword set
	words := [96]string{
		"a", "an", "and", "are", "as", "at", "be", "been",
		"being", "between", "both", "but", "by", "can", "could", "did",
		"do", "does", "doing", "done", "down", "during", "each", "few",
		"for", "from", "further", "had", "has", "have", "having", "he",
		"her", "here", "hers", "him", "his", "how", "i", "if",
		"in", "into", "is", "it", "its", "itself", "just", "me",
		"more", "most", "my", "no", "nor", "not", "now", "of",
		"off", "on", "once", "only", "or", "other", "our", "out",
		"over", "own", "same", "she", "should", "so", "some", "such",
		"than", "that", "the", "their", "them", "then", "there", "these",
		"they", "this", "those", "through", "to", "too", "under", "until",
		"up", "very", "was", "we", "were", "what", "when", "with",
	}
	for w in words {
		stopword_insert(sf, w)
	}
}

is_stopword :: proc "contextless" (sf: ^StopwordFilter, word: []u8) -> bool {
	if len(word) == 0 {
		return true
	}
	h := hash_ascii_lower(word)
	idx := int(h & (STOPWORD_TABLE_CAP - 1))
	for _ in 0 ..< STOPWORD_TABLE_CAP {
		slot := &sf.slots[idx]
		if !slot.used {
			return false
		}
		if slot.hash == h && bytes_eq_str(word, slot.word) {
			return true
		}
		idx = (idx + 1) & (STOPWORD_TABLE_CAP - 1)
	}
	return false
}
