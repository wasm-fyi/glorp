package main

import "core:simd"

// Monoid vector:
//   lane 0: count       (additive)
//   lane 1: weight_sum  (additive)
//   lane 2: max_prio    (max)
//   lane 3: inv_min_key (max of (0xFFFFFFFF - key), identity = 0)
Measure :: simd.u32x4

MEASURE_EMPTY :: Measure{0, 0, 0, 0}

measure_leaf :: #force_inline proc "contextless" (key: u32, weight: u32, prio: u32) -> Measure {
	return Measure{1, weight, prio, 0xFFFFFFFF - key}
}

mappend :: #force_inline proc "contextless" (a, b: Measure) -> Measure {
	va := simd.u32x4(a)
	vb := simd.u32x4(b)
	adds := va + vb
	maxs := simd.max(va, vb)
	// Take lanes 0,1 from adds and lanes 2,3 (indices 6,7) from maxs
	return simd.shuffle(adds, maxs, 0, 1, 6, 7)
}

m_count :: #force_inline proc "contextless" (m: Measure) -> u32 {
	return simd.extract(simd.u32x4(m), 0)
}

m_weight :: #force_inline proc "contextless" (m: Measure) -> u32 {
	return simd.extract(simd.u32x4(m), 1)
}

m_max_prio :: #force_inline proc "contextless" (m: Measure) -> u32 {
	return simd.extract(simd.u32x4(m), 2)
}

m_min_key :: #force_inline proc "contextless" (m: Measure) -> u32 {
	return 0xFFFFFFFF - simd.extract(simd.u32x4(m), 3)
}

NodeId :: u32
TreeId :: u32

NodeKind :: enum u8 {
	Leaf  = 0,
	Node2 = 1,
	Node3 = 2,
}

Node :: struct {
	measure: Measure,
	key:     u32,
	weight:  u32,
	prio:    u32,
	child:   [3]NodeId,
	kind:    NodeKind,
}

Digit :: struct {
	items:   [4]NodeId,
	len:     u8,
	measure: Measure,
}

TreeKind :: enum u8 {
	Empty  = 0,
	Single = 1,
	Deep   = 2,
}

Tree :: struct {
	measure: Measure,
	prefix:  Digit,
	suffix:  Digit,
	spine:   TreeId,
	single:  NodeId,
	kind:    TreeKind,
}

MAX_NODES :: 65536
MAX_TREES :: 65536

g_nodes: [MAX_NODES]Node
g_trees: [MAX_TREES]Tree
g_node_len: u32
g_tree_len: u32
g_empty_tree: TreeId

ft_reset :: proc "contextless" () {
	g_node_len = 1 // 0 reserved as null
	g_tree_len = 1 // 0 reserved as empty
	g_trees[0] = Tree{kind = .Empty, measure = MEASURE_EMPTY}
	g_empty_tree = 0
}

alloc_leaf :: proc "contextless" (key: u32, weight: u32, prio: u32) -> NodeId {
	id := g_node_len
	g_node_len += 1
	g_nodes[id] = Node{
		kind    = .Leaf,
		key     = key,
		weight  = weight,
		prio    = prio,
		measure = measure_leaf(key, weight, prio),
	}
	return id
}

make_node2 :: proc "contextless" (a, b: NodeId) -> NodeId {
	id := g_node_len
	g_node_len += 1
	m := mappend(g_nodes[a].measure, g_nodes[b].measure)
	g_nodes[id] = Node{
		kind    = .Node2,
		child   = {a, b, 0},
		measure = m,
	}
	return id
}

make_node3 :: proc "contextless" (a, b, c: NodeId) -> NodeId {
	id := g_node_len
	g_node_len += 1
	m := mappend(mappend(g_nodes[a].measure, g_nodes[b].measure), g_nodes[c].measure)
	g_nodes[id] = Node{
		kind    = .Node3,
		child   = {a, b, c},
		measure = m,
	}
	return id
}

make_digit1 :: #force_inline proc "contextless" (a: NodeId) -> Digit {
	return Digit{items = {a, 0, 0, 0}, len = 1, measure = g_nodes[a].measure}
}

make_digit2 :: #force_inline proc "contextless" (a, b: NodeId) -> Digit {
	return Digit{items = {a, b, 0, 0}, len = 2, measure = mappend(g_nodes[a].measure, g_nodes[b].measure)}
}

make_digit3 :: #force_inline proc "contextless" (a, b, c: NodeId) -> Digit {
	m := mappend(mappend(g_nodes[a].measure, g_nodes[b].measure), g_nodes[c].measure)
	return Digit{items = {a, b, c, 0}, len = 3, measure = m}
}

make_digit4 :: #force_inline proc "contextless" (a, b, c, d: NodeId) -> Digit {
	m1 := mappend(g_nodes[a].measure, g_nodes[b].measure)
	m2 := mappend(g_nodes[c].measure, g_nodes[d].measure)
	return Digit{items = {a, b, c, d}, len = 4, measure = mappend(m1, m2)}
}

digit_from_slice :: proc "contextless" (arr: []NodeId) -> Digit {
	switch len(arr) {
	case 1:
		return make_digit1(arr[0])
	case 2:
		return make_digit2(arr[0], arr[1])
	case 3:
		return make_digit3(arr[0], arr[1], arr[2])
	case 4:
		return make_digit4(arr[0], arr[1], arr[2], arr[3])
	}
	return Digit{}
}

digit_from_node :: proc "contextless" (nid: NodeId) -> Digit {
	n := &g_nodes[nid]
	if n.kind == .Node2 {
		return make_digit2(n.child[0], n.child[1])
	}
	return make_digit3(n.child[0], n.child[1], n.child[2])
}

tree_measure :: #force_inline proc "contextless" (tid: TreeId) -> Measure {
	return g_trees[tid].measure
}

make_single :: proc "contextless" (nid: NodeId) -> TreeId {
	id := g_tree_len
	g_tree_len += 1
	g_trees[id] = Tree{
		kind    = .Single,
		single  = nid,
		measure = g_nodes[nid].measure,
	}
	return id
}

make_deep :: proc "contextless" (pr: Digit, sp: TreeId, sf: Digit) -> TreeId {
	id := g_tree_len
	g_tree_len += 1
	m := mappend(mappend(pr.measure, g_trees[sp].measure), sf.measure)
	g_trees[id] = Tree{
		kind    = .Deep,
		prefix  = pr,
		spine   = sp,
		suffix  = sf,
		measure = m,
	}
	return id
}

tree_from_digit :: proc "contextless" (d: Digit) -> TreeId {
	switch d.len {
	case 0:
		return g_empty_tree
	case 1:
		return make_single(d.items[0])
	case 2:
		return make_deep(make_digit1(d.items[0]), g_empty_tree, make_digit1(d.items[1]))
	case 3:
		return make_deep(make_digit2(d.items[0], d.items[1]), g_empty_tree, make_digit1(d.items[2]))
	case 4:
		return make_deep(make_digit2(d.items[0], d.items[1]), g_empty_tree, make_digit2(d.items[2], d.items[3]))
	}
	return g_empty_tree
}

ft_push_front :: proc "contextless" (tid: TreeId, x: NodeId) -> TreeId {
	t := g_trees[tid]
	switch t.kind {
	case .Empty:
		return make_single(x)
	case .Single:
		return make_deep(make_digit1(x), g_empty_tree, make_digit1(t.single))
	case .Deep:
		if t.prefix.len == 4 {
			n3 := make_node3(t.prefix.items[1], t.prefix.items[2], t.prefix.items[3])
			new_sp := ft_push_front(t.spine, n3)
			return make_deep(make_digit2(x, t.prefix.items[0]), new_sp, t.suffix)
		}
		buf: [4]NodeId
		buf[0] = x
		for i in 0 ..< int(t.prefix.len) {
			buf[i + 1] = t.prefix.items[i]
		}
		return make_deep(digit_from_slice(buf[:int(t.prefix.len) + 1]), t.spine, t.suffix)
	}
	return g_empty_tree
}

ft_push_back :: proc "contextless" (tid: TreeId, x: NodeId) -> TreeId {
	t := g_trees[tid]
	switch t.kind {
	case .Empty:
		return make_single(x)
	case .Single:
		return make_deep(make_digit1(t.single), g_empty_tree, make_digit1(x))
	case .Deep:
		if t.suffix.len == 4 {
			n3 := make_node3(t.suffix.items[0], t.suffix.items[1], t.suffix.items[2])
			new_sp := ft_push_back(t.spine, n3)
			return make_deep(t.prefix, new_sp, make_digit2(t.suffix.items[3], x))
		}
		buf: [4]NodeId
		for i in 0 ..< int(t.suffix.len) {
			buf[i] = t.suffix.items[i]
		}
		buf[int(t.suffix.len)] = x
		return make_deep(t.prefix, t.spine, digit_from_slice(buf[:int(t.suffix.len) + 1]))
	}
	return g_empty_tree
}

ft_pop_front :: proc "contextless" (tid: TreeId) -> (head: NodeId, rest: TreeId, ok: bool) {
	t := g_trees[tid]
	switch t.kind {
	case .Empty:
		return 0, g_empty_tree, false
	case .Single:
		return t.single, g_empty_tree, true
	case .Deep:
		head = t.prefix.items[0]
		if t.prefix.len > 1 {
			new_pr := digit_from_slice(t.prefix.items[1:int(t.prefix.len)])
			return head, make_deep(new_pr, t.spine, t.suffix), true
		}
		sp_head, sp_rest, sp_ok := ft_pop_front(t.spine)
		if sp_ok {
			return head, make_deep(digit_from_node(sp_head), sp_rest, t.suffix), true
		}
		return head, tree_from_digit(t.suffix), true
	}
	return 0, g_empty_tree, false
}

ft_pop_back :: proc "contextless" (tid: TreeId) -> (rest: TreeId, tail: NodeId, ok: bool) {
	t := g_trees[tid]
	switch t.kind {
	case .Empty:
		return g_empty_tree, 0, false
	case .Single:
		return g_empty_tree, t.single, true
	case .Deep:
		n := int(t.suffix.len)
		tail = t.suffix.items[n - 1]
		if n > 1 {
			new_sf := digit_from_slice(t.suffix.items[:n - 1])
			return make_deep(t.prefix, t.spine, new_sf), tail, true
		}
		sp_rest, sp_tail, sp_ok := ft_pop_back(t.spine)
		if sp_ok {
			return make_deep(t.prefix, sp_rest, digit_from_node(sp_tail)), tail, true
		}
		return tree_from_digit(t.prefix), tail, true
	}
	return g_empty_tree, 0, false
}

deep_l :: proc "contextless" (pr: []NodeId, sp: TreeId, sf: Digit) -> TreeId {
	if len(pr) > 0 {
		return make_deep(digit_from_slice(pr), sp, sf)
	}
	sp_head, sp_rest, sp_ok := ft_pop_front(sp)
	if sp_ok {
		return make_deep(digit_from_node(sp_head), sp_rest, sf)
	}
	return tree_from_digit(sf)
}

deep_r :: proc "contextless" (pr: Digit, sp: TreeId, sf: []NodeId) -> TreeId {
	if len(sf) > 0 {
		return make_deep(pr, sp, digit_from_slice(sf))
	}
	sp_rest, sp_tail, sp_ok := ft_pop_back(sp)
	if sp_ok {
		return make_deep(pr, sp_rest, digit_from_node(sp_tail))
	}
	return tree_from_digit(pr)
}

// Group 2..12 nodes into Node2 / Node3 chunks per Hinze-Paterson `nodes`
group_nodes :: proc "contextless" (xs: []NodeId, out: []NodeId) -> int {
	n := len(xs)
	idx := 0
	out_n := 0
	for n - idx > 4 {
		out[out_n] = make_node3(xs[idx], xs[idx + 1], xs[idx + 2])
		out_n += 1
		idx += 3
	}
	rem := n - idx
	switch rem {
	case 2:
		out[out_n] = make_node2(xs[idx], xs[idx + 1])
		out_n += 1
	case 3:
		out[out_n] = make_node3(xs[idx], xs[idx + 1], xs[idx + 2])
		out_n += 1
	case 4:
		out[out_n] = make_node2(xs[idx], xs[idx + 1])
		out[out_n + 1] = make_node2(xs[idx + 2], xs[idx + 3])
		out_n += 2
	}
	return out_n
}

app3 :: proc "contextless" (t1: TreeId, mid: []NodeId, t2: TreeId) -> TreeId {
	a := g_trees[t1]
	b := g_trees[t2]

	if a.kind == .Empty {
		cur := t2
		for i := len(mid) - 1; i >= 0; i -= 1 {
			cur = ft_push_front(cur, mid[i])
		}
		return cur
	}
	if b.kind == .Empty {
		cur := t1
		for i in 0 ..< len(mid) {
			cur = ft_push_back(cur, mid[i])
		}
		return cur
	}
	if a.kind == .Single {
		cur := t2
		for i := len(mid) - 1; i >= 0; i -= 1 {
			cur = ft_push_front(cur, mid[i])
		}
		return ft_push_front(cur, a.single)
	}
	if b.kind == .Single {
		cur := t1
		for i in 0 ..< len(mid) {
			cur = ft_push_back(cur, mid[i])
		}
		return ft_push_back(cur, b.single)
	}

	// Both Deep: combine a.suffix + mid + b.prefix (up to 4 + 4 + 4 = 12 items)
	flat: [16]NodeId
	k := 0
	for i in 0 ..< int(a.suffix.len) {
		flat[k] = a.suffix.items[i]
		k += 1
	}
	for i in 0 ..< len(mid) {
		flat[k] = mid[i]
		k += 1
	}
	for i in 0 ..< int(b.prefix.len) {
		flat[k] = b.prefix.items[i]
		k += 1
	}

	grouped: [8]NodeId
	gn := group_nodes(flat[:k], grouped[:])
	new_sp := app3(a.spine, grouped[:gn], b.spine)
	return make_deep(a.prefix, new_sp, b.suffix)
}

ft_concat :: proc "contextless" (t1, t2: TreeId) -> TreeId {
	empty: [0]NodeId
	return app3(t1, empty[:], t2)
}

SplitPredKind :: enum u8 {
	ByCount  = 0,
	ByWeight = 1,
	ByPrio   = 2,
}

eval_pred :: #force_inline proc "contextless" (m: Measure, kind: SplitPredKind, thresh: u32) -> bool {
	switch kind {
	case .ByCount:
		return m_count(m) > thresh
	case .ByWeight:
		return m_weight(m) >= thresh
	case .ByPrio:
		return m_max_prio(m) >= thresh
	}
	return false
}

split_digit :: proc "contextless" (
	d: Digit,
	acc_in: Measure,
	kind: SplitPredKind,
	thresh: u32,
	left_out: []NodeId,
	right_out: []NodeId,
) -> (ln: int, mid: NodeId, rn: int) {
	acc := acc_in
	n := int(d.len)
	for i in 0 ..< n {
		item := d.items[i]
		acc = mappend(acc, g_nodes[item].measure)
		if eval_pred(acc, kind, thresh) || i == n - 1 {
			for j in 0 ..< i {
				left_out[j] = d.items[j]
			}
			for j in i + 1 ..< n {
				right_out[j - (i + 1)] = d.items[j]
			}
			return i, item, n - 1 - i
		}
	}
	return 0, d.items[0], 0
}

split_tree :: proc "contextless" (
	tid: TreeId,
	acc_in: Measure,
	kind: SplitPredKind,
	thresh: u32,
) -> (left: TreeId, elem: NodeId, right: TreeId) {
	t := g_trees[tid]
	if t.kind == .Single {
		return g_empty_tree, t.single, g_empty_tree
	}
	vpr := mappend(acc_in, t.prefix.measure)
	lbuf: [4]NodeId
	rbuf: [4]NodeId

	if eval_pred(vpr, kind, thresh) {
		ln, mid, rn := split_digit(t.prefix, acc_in, kind, thresh, lbuf[:], rbuf[:])
		return tree_from_digit(digit_from_slice(lbuf[:ln])), mid, deep_l(rbuf[:rn], t.spine, t.suffix)
	}

	vsp := mappend(vpr, g_trees[t.spine].measure)
	if eval_pred(vsp, kind, thresh) {
		ml, xs, mr := split_tree(t.spine, vpr, kind, thresh)
		xs_digit := digit_from_node(xs)
		acc_xs := mappend(vpr, g_trees[ml].measure)
		ln, mid, rn := split_digit(xs_digit, acc_xs, kind, thresh, lbuf[:], rbuf[:])
		return deep_r(t.prefix, ml, lbuf[:ln]), mid, deep_l(rbuf[:rn], mr, t.suffix)
	}

	ln, mid, rn := split_digit(t.suffix, vsp, kind, thresh, lbuf[:], rbuf[:])
	return deep_r(t.prefix, t.spine, lbuf[:ln]), mid, tree_from_digit(digit_from_slice(rbuf[:rn]))
}

// Descend from a split node (if internal) down to leaf level
ft_split :: proc "contextless" (
	tid: TreeId,
	kind: SplitPredKind,
	thresh: u32,
) -> (left: TreeId, elem: NodeId, right: TreeId, ok: bool) {
	t := g_trees[tid]
	if t.kind == .Empty {
		return g_empty_tree, 0, g_empty_tree, false
	}
	if !eval_pred(t.measure, kind, thresh) {
		return tid, 0, g_empty_tree, false
	}
	l, x, r := split_tree(tid, MEASURE_EMPTY, kind, thresh)
	return l, x, r, true
}

collect_node :: proc "contextless" (nid: NodeId, out: []NodeId, pos: ^int) {
	n := &g_nodes[nid]
	if n.kind == .Leaf {
		out[pos^] = nid
		pos^ += 1
		return
	}
	cnt := n.kind == .Node2 ? 2 : 3
	for i in 0 ..< cnt {
		collect_node(n.child[i], out, pos)
	}
}

ft_collect :: proc "contextless" (tid: TreeId, out: []NodeId, pos: ^int) {
	t := g_trees[tid]
	switch t.kind {
	case .Empty:
		return
	case .Single:
		collect_node(t.single, out, pos)
	case .Deep:
		for i in 0 ..< int(t.prefix.len) {
			collect_node(t.prefix.items[i], out, pos)
		}
		ft_collect(t.spine, out, pos)
		for i in 0 ..< int(t.suffix.len) {
			collect_node(t.suffix.items[i], out, pos)
		}
	}
}
