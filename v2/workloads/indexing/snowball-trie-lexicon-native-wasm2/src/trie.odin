package main

MAX_TRIE_NODES :: 4096
MAX_WORD_LEN   :: 32
MAX_TOP_K      :: 16

TrieNode :: struct {
	children:         [26]u16,
	freq:             u32,
	max_subtree_freq: u32,
}

PrefixTrie :: struct {
	nodes:          [MAX_TRIE_NODES]TrieNode,
	node_count:     u16,
	unique_terms:   u32,
	total_postings: u64,
	nodes_visited:  u64,
	pruned_branches: u64,
}

Completion :: struct {
	word: [MAX_WORD_LEN]u8,
	len:  u8,
	freq: u32,
}

trie_init :: proc "contextless" (t: ^PrefixTrie) {
	t.node_count = 1
	t.unique_terms = 0
	t.total_postings = 0
	t.nodes_visited = 0
	t.pruned_branches = 0
	t.nodes[0] = TrieNode{}
}

trie_insert :: proc "contextless" (t: ^PrefixTrie, word: []u8, weight: u32) -> bool {
	if len(word) == 0 || len(word) > MAX_WORD_LEN {
		return false
	}
	path: [MAX_WORD_LEN + 1]u16
	path_len := 0
	cur: u16 = 0
	path[0] = 0
	path_len = 1

	for b in word {
		if b < 'a' || b > 'z' {
			return false
		}
		ci := int(b - 'a')
		nxt := t.nodes[cur].children[ci]
		if nxt == 0 {
			if int(t.node_count) >= MAX_TRIE_NODES {
				return false
			}
			nxt = t.node_count
			t.node_count += 1
			t.nodes[nxt] = TrieNode{}
			t.nodes[cur].children[ci] = nxt
		}
		cur = nxt
		path[path_len] = cur
		path_len += 1
	}

	if t.nodes[cur].freq == 0 {
		t.unique_terms += 1
	}
	t.nodes[cur].freq += weight
	t.total_postings += u64(weight)
	new_freq := t.nodes[cur].freq

	for i := path_len - 1; i >= 0; i -= 1 {
		idx := path[i]
		if new_freq > t.nodes[idx].max_subtree_freq {
			t.nodes[idx].max_subtree_freq = new_freq
		}
	}
	return true
}

completion_better :: proc "contextless" (a: ^Completion, b: ^Completion) -> bool {
	if a.freq != b.freq {
		return a.freq > b.freq
	}
	min_l := int(a.len < b.len ? a.len : b.len)
	for i in 0 ..< min_l {
		if a.word[i] != b.word[i] {
			return a.word[i] < b.word[i]
		}
	}
	return a.len < b.len
}

insert_top_k :: proc "contextless" (
	res: []Completion,
	res_len: ^int,
	k: int,
	word_buf: []u8,
	wlen: int,
	freq: u32,
) {
	cand := Completion{len = u8(wlen), freq = freq}
	for i in 0 ..< wlen {
		cand.word[i] = word_buf[i]
	}

	if res_len^ < k {
		pos := res_len^
		for pos > 0 && completion_better(&cand, &res[pos - 1]) {
			res[pos] = res[pos - 1]
			pos -= 1
		}
		res[pos] = cand
		res_len^ += 1
		return
	}

	if !completion_better(&cand, &res[k - 1]) {
		return
	}
	pos := k - 1
	for pos > 0 && completion_better(&cand, &res[pos - 1]) {
		res[pos] = res[pos - 1]
		pos -= 1
	}
	res[pos] = cand
}

bounded_dfs :: proc "contextless" (
	t: ^PrefixTrie,
	node_idx: u16,
	word_buf: ^[MAX_WORD_LEN]u8,
	depth: int,
	k: int,
	res: []Completion,
	res_len: ^int,
) {
	t.nodes_visited += 1
	n := &t.nodes[node_idx]

	// Branch-and-bound prune: if max_subtree_freq is strictly below k-th best freq, skip subtree
	if res_len^ >= k && n.max_subtree_freq < res[k - 1].freq {
		t.pruned_branches += 1
		return
	}

	if n.freq > 0 {
		insert_top_k(res, res_len, k, word_buf[:], depth, n.freq)
	}

	if depth >= MAX_WORD_LEN {
		return
	}

	// Collect active children and sort descending by max_subtree_freq to tighten bound early
	child_idx: [26]u16
	child_ch: [26]u8
	child_max: [26]u32
	c_cnt := 0

	for ci in 0 ..< 26 {
		c := n.children[ci]
		if c != 0 {
			child_idx[c_cnt] = c
			child_ch[c_cnt] = u8('a' + ci)
			child_max[c_cnt] = t.nodes[c].max_subtree_freq
			c_cnt += 1
		}
	}

	for i := 1; i < c_cnt; i += 1 {
		idx_v := child_idx[i]
		ch_v := child_ch[i]
		mx_v := child_max[i]
		j := i - 1
		for j >= 0 && (child_max[j] < mx_v || (child_max[j] == mx_v && child_ch[j] > ch_v)) {
			child_idx[j + 1] = child_idx[j]
			child_ch[j + 1] = child_ch[j]
			child_max[j + 1] = child_max[j]
			j -= 1
		}
		child_idx[j + 1] = idx_v
		child_ch[j + 1] = ch_v
		child_max[j + 1] = mx_v
	}

	for i in 0 ..< c_cnt {
		if res_len^ >= k && child_max[i] < res[k - 1].freq {
			t.pruned_branches += u64(c_cnt - i)
			break
		}
		word_buf[depth] = child_ch[i]
		bounded_dfs(t, child_idx[i], word_buf, depth + 1, k, res, res_len)
	}
}

trie_autocomplete :: proc "contextless" (
	t: ^PrefixTrie,
	prefix: string,
	k: int,
	out: []Completion,
) -> int {
	pb := transmute([]u8)prefix
	if len(pb) > MAX_WORD_LEN || k <= 0 {
		return 0
	}

	word_buf: [MAX_WORD_LEN]u8
	cur: u16 = 0
	for i in 0 ..< len(pb) {
		b := pb[i]
		if b < 'a' || b > 'z' {
			return 0
		}
		nxt := t.nodes[cur].children[int(b - 'a')]
		if nxt == 0 {
			return 0
		}
		word_buf[i] = b
		cur = nxt
	}

	res_len := 0
	lim := k < len(out) ? k : len(out)
	bounded_dfs(t, cur, &word_buf, len(pb), lim, out, &res_len)
	return res_len
}

// Exhaustive unpruned reference DFS for verification
exhaustive_dfs :: proc "contextless" (
	t: ^PrefixTrie,
	node_idx: u16,
	word_buf: ^[MAX_WORD_LEN]u8,
	depth: int,
	k: int,
	res: []Completion,
	res_len: ^int,
) {
	n := &t.nodes[node_idx]
	if n.freq > 0 {
		insert_top_k(res, res_len, k, word_buf[:], depth, n.freq)
	}
	if depth >= MAX_WORD_LEN {
		return
	}
	for ci in 0 ..< 26 {
		c := n.children[ci]
		if c != 0 {
			word_buf[depth] = u8('a' + ci)
			exhaustive_dfs(t, c, word_buf, depth + 1, k, res, res_len)
		}
	}
}

trie_autocomplete_exact :: proc "contextless" (
	t: ^PrefixTrie,
	prefix: string,
	k: int,
	out: []Completion,
) -> int {
	pb := transmute([]u8)prefix
	if len(pb) > MAX_WORD_LEN || k <= 0 {
		return 0
	}
	word_buf: [MAX_WORD_LEN]u8
	cur: u16 = 0
	for i in 0 ..< len(pb) {
		b := pb[i]
		if b < 'a' || b > 'z' {
			return 0
		}
		nxt := t.nodes[cur].children[int(b - 'a')]
		if nxt == 0 {
			return 0
		}
		word_buf[i] = b
		cur = nxt
	}
	res_len := 0
	lim := k < len(out) ? k : len(out)
	exhaustive_dfs(t, cur, &word_buf, len(pb), lim, out, &res_len)
	return res_len
}
