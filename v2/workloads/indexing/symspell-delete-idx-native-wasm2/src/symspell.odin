package main

MAX_WORDS    :: 800
WORD_BUF_CAP :: 16384
DEL_BUF_CAP  :: 262144
HASH_CAP     :: 32768 // power of 2
HASH_MASK    :: HASH_CAP - 1
MAX_POSTINGS :: 65536

DictWord :: struct {
	off:      u32,
	len:      u8,
	freq:     u32,
	seen_gen: u32,
}

HashSlot :: struct {
	hash:         u64,
	del_off:      u32,
	del_len:      u8,
	head:         i32,
	last_word_id: i32,
	q_seen_gen:   u32,
}

Posting :: struct {
	word_id: u16,
	next:    i32,
}

SuggestItem :: struct {
	word_id: u16,
	dist:    u8,
	freq:    u32,
}

SymSpellIndex :: struct {
	max_edit:     int,
	word_buf:     [WORD_BUF_CAP]u8,
	word_buf_len: u32,
	words:        [MAX_WORDS]DictWord,
	num_words:    int,

	del_buf:      [DEL_BUF_CAP]u8,
	del_buf_len:  u32,
	table:        [HASH_CAP]HashSlot,
	num_variants: int,

	postings:     [MAX_POSTINGS]Posting,
	num_postings: int,

	gen_counter:  u32,
}

symspell_init :: proc "contextless" (idx: ^SymSpellIndex, max_edit: int) {
	idx.max_edit = max_edit
	idx.word_buf_len = 0
	idx.num_words = 0
	idx.del_buf_len = 0
	idx.num_variants = 0
	idx.num_postings = 0
	idx.gen_counter = 1

	for i := 0; i < HASH_CAP; i += 1 {
		idx.table[i].head = -1
		idx.table[i].last_word_id = -1
		idx.table[i].q_seen_gen = 0
	}
}

@(private)
hash_bytes :: proc "contextless" (s: []u8) -> u64 {
	h: u64 = 14695981039346656037
	for b in s {
		h ~= u64(b)
		h *= 1099511628211
	}
	return h
}

@(private)
bytes_eq :: proc "contextless" (a: []u8, b: []u8) -> bool {
	if len(a) != len(b) do return false
	for i := 0; i < len(a); i += 1 {
		if a[i] != b[i] do return false
	}
	return true
}

@(private)
find_or_insert_variant :: proc "contextless" (idx: ^SymSpellIndex, s: []u8) -> int {
	h := hash_bytes(s)
	slot_idx := int(h) & HASH_MASK
	for probe := 0; probe < HASH_CAP; probe += 1 {
		sl := &idx.table[slot_idx]
		if sl.head < 0 {
			// Empty slot -> insert new delete variant
			if int(idx.del_buf_len) + len(s) > DEL_BUF_CAP do return -1
			off := idx.del_buf_len
			for i := 0; i < len(s); i += 1 {
				idx.del_buf[off + u32(i)] = s[i]
			}
			idx.del_buf_len += u32(len(s))
			sl.hash = h
			sl.del_off = off
			sl.del_len = u8(len(s))
			sl.last_word_id = -1
			sl.q_seen_gen = 0
			// Allocate dummy/first posting marker? Wait: set head only when posting added,
			// so return slot_idx and let caller set head!
			idx.num_variants += 1
			return slot_idx
		}
		if sl.hash == h && int(sl.del_len) == len(s) {
			existing := idx.del_buf[sl.del_off : sl.del_off + u32(sl.del_len)]
			if bytes_eq(existing, s) do return slot_idx
		}
		slot_idx = (slot_idx + 1) & HASH_MASK
	}
	return -1
}

@(private)
find_variant :: proc "contextless" (idx: ^SymSpellIndex, s: []u8) -> int {
	h := hash_bytes(s)
	slot_idx := int(h) & HASH_MASK
	for probe := 0; probe < HASH_CAP; probe += 1 {
		sl := &idx.table[slot_idx]
		if sl.head < 0 do return -1
		if sl.hash == h && int(sl.del_len) == len(s) {
			existing := idx.del_buf[sl.del_off : sl.del_off + u32(sl.del_len)]
			if bytes_eq(existing, s) do return slot_idx
		}
		slot_idx = (slot_idx + 1) & HASH_MASK
	}
	return -1
}

@(private)
add_delete_posting :: proc "contextless" (idx: ^SymSpellIndex, s: []u8, word_id: i32) {
	if idx.num_postings >= MAX_POSTINGS do return
	slot_idx := find_or_insert_variant(idx, s)
	if slot_idx < 0 do return
	sl := &idx.table[slot_idx]
	if sl.last_word_id == word_id do return
	pid := i32(idx.num_postings)
	idx.num_postings += 1
	idx.postings[pid] = Posting{word_id = u16(word_id), next = sl.head}
	sl.head = pid
	sl.last_word_id = word_id
}

@(private)
gen_index_deletes :: proc "contextless" (idx: ^SymSpellIndex, buf: []u8, depth: int, start_i: int, word_id: i32) {
	add_delete_posting(idx, buf, word_id)
	if depth >= idx.max_edit || len(buf) <= 1 do return

	tmp: [32]u8
	n := len(buf)
	for i := start_i; i < n; i += 1 {
		k := 0
		for j := 0; j < n; j += 1 {
			if j != i {
				tmp[k] = buf[j]
				k += 1
			}
		}
		gen_index_deletes(idx, tmp[:k], depth + 1, i, word_id)
	}
}

symspell_add_word :: proc "contextless" (idx: ^SymSpellIndex, word: []u8, freq: u32) -> bool {
	if idx.num_words >= MAX_WORDS || len(word) == 0 || len(word) > 32 do return false
	if int(idx.word_buf_len) + len(word) > WORD_BUF_CAP do return false

	wid := idx.num_words
	off := idx.word_buf_len
	for i := 0; i < len(word); i += 1 {
		idx.word_buf[off + u32(i)] = word[i]
	}
	idx.word_buf_len += u32(len(word))
	idx.words[wid] = DictWord{off = off, len = u8(len(word)), freq = freq, seen_gen = 0}
	idx.num_words += 1

	tmp: [32]u8
	for i := 0; i < len(word); i += 1 {
		tmp[i] = word[i]
	}
	gen_index_deletes(idx, tmp[:len(word)], 0, 0, i32(wid))
	return true
}

@(private)
insert_suggestion :: proc "contextless" (out: []SuggestItem, cnt: ^int, item: SuggestItem) {
	// Insertion sort maintaining (dist ASC, freq DESC, word_id ASC) up to len(out)
	n := cnt^
	cap_n := len(out)
	pos := n
	for pos > 0 {
		prev := out[pos - 1]
		better := false
		if item.dist < prev.dist {
			better = true
		} else if item.dist == prev.dist {
			if item.freq > prev.freq {
				better = true
			} else if item.freq == prev.freq && item.word_id < prev.word_id {
				better = true
			}
		}
		if !better do break
		if pos < cap_n {
			out[pos] = prev
		}
		pos -= 1
	}
	if pos < cap_n {
		out[pos] = item
		if n < cap_n do cnt^ = n + 1
	}
}

@(private)
probe_query_deletes :: proc "contextless" (
	idx: ^SymSpellIndex,
	query: []u8,
	cur: []u8,
	depth: int,
	start_i: int,
	max_dist: int,
	gen: u32,
	out: []SuggestItem,
	out_cnt: ^int,
) {
	slot_idx := find_variant(idx, cur)
	if slot_idx >= 0 {
		sl := &idx.table[slot_idx]
		if sl.q_seen_gen != gen {
			sl.q_seen_gen = gen
			pid := sl.head
			for pid >= 0 {
				p := idx.postings[pid]
				w := &idx.words[p.word_id]
				if w.seen_gen != gen {
					w.seen_gen = gen
					w_bytes := idx.word_buf[w.off : w.off + u32(w.len)]
					dist := damerau_levenshtein(query, w_bytes, max_dist)
					if dist <= max_dist {
						insert_suggestion(out, out_cnt, SuggestItem{
							word_id = p.word_id,
							dist    = u8(dist),
							freq    = w.freq,
						})
					}
				}
				pid = p.next
			}
		}
	}

	if depth >= max_dist || len(cur) <= 1 do return
	tmp: [32]u8
	n := len(cur)
	for i := start_i; i < n; i += 1 {
		k := 0
		for j := 0; j < n; j += 1 {
			if j != i {
				tmp[k] = cur[j]
				k += 1
			}
		}
		probe_query_deletes(idx, query, tmp[:k], depth + 1, i, max_dist, gen, out, out_cnt)
	}
}

symspell_lookup :: proc "contextless" (
	idx: ^SymSpellIndex,
	query: []u8,
	max_dist_in: int,
	out: []SuggestItem,
) -> int {
	max_dist := max_dist_in
	if max_dist > idx.max_edit do max_dist = idx.max_edit
	if len(query) == 0 || len(query) > 32 do return 0

	idx.gen_counter += 1
	gen := idx.gen_counter
	cnt := 0

	tmp: [32]u8
	for i := 0; i < len(query); i += 1 {
		tmp[i] = query[i]
	}
	probe_query_deletes(idx, query, tmp[:len(query)], 0, 0, max_dist, gen, out, &cnt)
	return cnt
}
