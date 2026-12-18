package main

NIL_NODE :: u16(0xFFFF)
EMPTY_VAL :: i32(-1)

MAX_VEB8 :: 260
MAX_VEB4 :: 4500
MAX_VEB2 :: 22000

Veb2 :: struct {
	min:  i8,
	max:  i8,
	mask: u8,
}

Veb4 :: struct {
	min:     i16,
	max:     i16,
	summary: u16,
	cluster: [4]u16,
}

Veb8 :: struct {
	min:     i16,
	max:     i16,
	summary: u16,
	cluster: [16]u16,
}

Veb16 :: struct {
	min:     i32,
	max:     i32,
	summary: u16,
	cluster: [256]u16,
}

VebTree :: struct {
	root:  Veb16,
	pool8: [MAX_VEB8]Veb8,
	pool4: [MAX_VEB4]Veb4,
	pool2: [MAX_VEB2]Veb2,
	used8: u16,
	used4: u16,
	used2: u16,
}

veb_init :: proc "contextless" (t: ^VebTree) {
	t.used8 = 0
	t.used4 = 0
	t.used2 = 0
	t.root.min = EMPTY_VAL
	t.root.max = EMPTY_VAL
	t.root.summary = NIL_NODE
	for i := 0; i < 256; i += 1 {
		t.root.cluster[i] = NIL_NODE
	}
}

@(private)
alloc_veb2 :: proc "contextless" (t: ^VebTree) -> u16 {
	if int(t.used2) >= MAX_VEB2 do return NIL_NODE
	id := t.used2
	t.used2 += 1
	t.pool2[id] = Veb2{min = -1, max = -1, mask = 0}
	return id
}

@(private)
alloc_veb4 :: proc "contextless" (t: ^VebTree) -> u16 {
	if int(t.used4) >= MAX_VEB4 do return NIL_NODE
	id := t.used4
	t.used4 += 1
	t.pool4[id].min = -1
	t.pool4[id].max = -1
	t.pool4[id].summary = NIL_NODE
	for i := 0; i < 4; i += 1 {
		t.pool4[id].cluster[i] = NIL_NODE
	}
	return id
}

@(private)
alloc_veb8 :: proc "contextless" (t: ^VebTree) -> u16 {
	if int(t.used8) >= MAX_VEB8 do return NIL_NODE
	id := t.used8
	t.used8 += 1
	t.pool8[id].min = -1
	t.pool8[id].max = -1
	t.pool8[id].summary = NIL_NODE
	for i := 0; i < 16; i += 1 {
		t.pool8[id].cluster[i] = NIL_NODE
	}
	return id
}

// --- Veb2 (U = 4, keys 0..3) ---

@(private)
veb2_recompute_minmax :: proc "contextless" (n: ^Veb2) {
	if n.mask == 0 {
		n.min = -1
		n.max = -1
		return
	}
	lo: i8 = 0
	for lo < 4 && (n.mask & (u8(1) << u8(lo))) == 0 {
		lo += 1
	}
	hi: i8 = 3
	for hi >= 0 && (n.mask & (u8(1) << u8(hi))) == 0 {
		hi -= 1
	}
	n.min = lo
	n.max = hi
}

@(private)
veb2_member :: proc "contextless" (t: ^VebTree, id: u16, x: i32) -> bool {
	if id == NIL_NODE do return false
	return (t.pool2[id].mask & (u8(1) << u8(x))) != 0
}

@(private)
veb2_insert :: proc "contextless" (t: ^VebTree, id: u16, x: i32) {
	n := &t.pool2[id]
	n.mask |= u8(1) << u8(x)
	veb2_recompute_minmax(n)
}

@(private)
veb2_delete :: proc "contextless" (t: ^VebTree, id: u16, x: i32) {
	if id == NIL_NODE do return
	n := &t.pool2[id]
	n.mask &= ~(u8(1) << u8(x))
	veb2_recompute_minmax(n)
}

@(private)
veb2_succ :: proc "contextless" (t: ^VebTree, id: u16, x: i32) -> i32 {
	if id == NIL_NODE do return EMPTY_VAL
	m := t.pool2[id].mask
	for k := x + 1; k < 4; k += 1 {
		if (m & (u8(1) << u8(k))) != 0 do return k
	}
	return EMPTY_VAL
}

@(private)
veb2_pred :: proc "contextless" (t: ^VebTree, id: u16, x: i32) -> i32 {
	if id == NIL_NODE do return EMPTY_VAL
	m := t.pool2[id].mask
	for k := x - 1; k >= 0; k -= 1 {
		if (m & (u8(1) << u8(k))) != 0 do return k
	}
	return EMPTY_VAL
}

// --- Veb4 (U = 16, 4 clusters of Veb2 + Veb2 summary) ---

@(private)
veb4_member :: proc "contextless" (t: ^VebTree, id: u16, x: i32) -> bool {
	if id == NIL_NODE do return false
	n := &t.pool4[id]
	if n.min < 0 do return false
	if x == i32(n.min) || x == i32(n.max) do return true
	return veb2_member(t, n.cluster[x >> 2], x & 3)
}

@(private)
veb4_insert :: proc "contextless" (t: ^VebTree, id: u16, x_in: i32) {
	n := &t.pool4[id]
	if n.min < 0 {
		n.min = i16(x_in)
		n.max = i16(x_in)
		return
	}
	x := x_in
	if x == i32(n.min) || x == i32(n.max) do return
	if x < i32(n.min) {
		tmp := i32(n.min)
		n.min = i16(x)
		x = tmp
	}
	hi := x >> 2
	lo := x & 3
	if n.cluster[hi] == NIL_NODE {
		n.cluster[hi] = alloc_veb2(t)
	}
	if n.summary == NIL_NODE {
		n.summary = alloc_veb2(t)
	}
	cid := n.cluster[hi]
	if t.pool2[cid].min < 0 {
		veb2_insert(t, n.summary, hi)
	}
	veb2_insert(t, cid, lo)
	if x > i32(n.max) {
		n.max = i16(x)
	}
}

@(private)
veb4_succ :: proc "contextless" (t: ^VebTree, id: u16, x: i32) -> i32 {
	if id == NIL_NODE do return EMPTY_VAL
	n := &t.pool4[id]
	if n.min < 0 do return EMPTY_VAL
	if x < i32(n.min) do return i32(n.min)
	hi := x >> 2
	lo := x & 3
	cid := n.cluster[hi]
	max_low: i32 = -1
	if cid != NIL_NODE do max_low = i32(t.pool2[cid].max)
	if max_low >= 0 && lo < max_low {
		offset := veb2_succ(t, cid, lo)
		return (hi << 2) | offset
	}
	succ_cluster := veb2_succ(t, n.summary, hi)
	if succ_cluster < 0 do return EMPTY_VAL
	offset := i32(t.pool2[n.cluster[succ_cluster]].min)
	return (succ_cluster << 2) | offset
}

@(private)
veb4_pred :: proc "contextless" (t: ^VebTree, id: u16, x: i32) -> i32 {
	if id == NIL_NODE do return EMPTY_VAL
	n := &t.pool4[id]
	if n.min < 0 do return EMPTY_VAL
	if x > i32(n.max) do return i32(n.max)
	hi := x >> 2
	lo := x & 3
	cid := n.cluster[hi]
	min_low: i32 = -1
	if cid != NIL_NODE do min_low = i32(t.pool2[cid].min)
	if min_low >= 0 && lo > min_low {
		offset := veb2_pred(t, cid, lo)
		return (hi << 2) | offset
	}
	pred_cluster := veb2_pred(t, n.summary, hi)
	if pred_cluster < 0 {
		if x > i32(n.min) do return i32(n.min)
		return EMPTY_VAL
	}
	offset := i32(t.pool2[n.cluster[pred_cluster]].max)
	return (pred_cluster << 2) | offset
}

@(private)
veb4_delete :: proc "contextless" (t: ^VebTree, id: u16, x_in: i32) {
	if id == NIL_NODE do return
	n := &t.pool4[id]
	if n.min < 0 do return
	if n.min == n.max {
		if x_in == i32(n.min) {
			n.min = -1
			n.max = -1
		}
		return
	}
	x := x_in
	if x == i32(n.min) {
		first_c: i32 = -1
		if n.summary != NIL_NODE do first_c = i32(t.pool2[n.summary].min)
		if first_c < 0 {
			n.min = n.max
			return
		}
		x = (first_c << 2) | i32(t.pool2[n.cluster[first_c]].min)
		n.min = i16(x)
	}
	hi := x >> 2
	lo := x & 3
	cid := n.cluster[hi]
	if cid != NIL_NODE {
		veb2_delete(t, cid, lo)
		if t.pool2[cid].min < 0 {
			veb2_delete(t, n.summary, hi)
			if x == i32(n.max) {
				sum_max: i32 = -1
				if n.summary != NIL_NODE do sum_max = i32(t.pool2[n.summary].max)
				if sum_max < 0 {
					n.max = n.min
				} else {
					n.max = i16((sum_max << 2) | i32(t.pool2[n.cluster[sum_max]].max))
				}
			}
		} else if x == i32(n.max) {
			n.max = i16((hi << 2) | i32(t.pool2[cid].max))
		}
	}
}

// --- Veb8 (U = 256, 16 clusters of Veb4 + Veb4 summary) ---

@(private)
veb8_member :: proc "contextless" (t: ^VebTree, id: u16, x: i32) -> bool {
	if id == NIL_NODE do return false
	n := &t.pool8[id]
	if n.min < 0 do return false
	if x == i32(n.min) || x == i32(n.max) do return true
	return veb4_member(t, n.cluster[x >> 4], x & 15)
}

@(private)
veb8_insert :: proc "contextless" (t: ^VebTree, id: u16, x_in: i32) {
	n := &t.pool8[id]
	if n.min < 0 {
		n.min = i16(x_in)
		n.max = i16(x_in)
		return
	}
	x := x_in
	if x == i32(n.min) || x == i32(n.max) do return
	if x < i32(n.min) {
		tmp := i32(n.min)
		n.min = i16(x)
		x = tmp
	}
	hi := x >> 4
	lo := x & 15
	if n.cluster[hi] == NIL_NODE {
		n.cluster[hi] = alloc_veb4(t)
	}
	if n.summary == NIL_NODE {
		n.summary = alloc_veb4(t)
	}
	cid := n.cluster[hi]
	if t.pool4[cid].min < 0 {
		veb4_insert(t, n.summary, hi)
	}
	veb4_insert(t, cid, lo)
	if x > i32(n.max) {
		n.max = i16(x)
	}
}

@(private)
veb8_succ :: proc "contextless" (t: ^VebTree, id: u16, x: i32) -> i32 {
	if id == NIL_NODE do return EMPTY_VAL
	n := &t.pool8[id]
	if n.min < 0 do return EMPTY_VAL
	if x < i32(n.min) do return i32(n.min)
	hi := x >> 4
	lo := x & 15
	cid := n.cluster[hi]
	max_low: i32 = -1
	if cid != NIL_NODE do max_low = i32(t.pool4[cid].max)
	if max_low >= 0 && lo < max_low {
		offset := veb4_succ(t, cid, lo)
		return (hi << 4) | offset
	}
	succ_cluster := veb4_succ(t, n.summary, hi)
	if succ_cluster < 0 do return EMPTY_VAL
	offset := i32(t.pool4[n.cluster[succ_cluster]].min)
	return (succ_cluster << 4) | offset
}

@(private)
veb8_pred :: proc "contextless" (t: ^VebTree, id: u16, x: i32) -> i32 {
	if id == NIL_NODE do return EMPTY_VAL
	n := &t.pool8[id]
	if n.min < 0 do return EMPTY_VAL
	if x > i32(n.max) do return i32(n.max)
	hi := x >> 4
	lo := x & 15
	cid := n.cluster[hi]
	min_low: i32 = -1
	if cid != NIL_NODE do min_low = i32(t.pool4[cid].min)
	if min_low >= 0 && lo > min_low {
		offset := veb4_pred(t, cid, lo)
		return (hi << 4) | offset
	}
	pred_cluster := veb4_pred(t, n.summary, hi)
	if pred_cluster < 0 {
		if x > i32(n.min) do return i32(n.min)
		return EMPTY_VAL
	}
	offset := i32(t.pool4[n.cluster[pred_cluster]].max)
	return (pred_cluster << 4) | offset
}

@(private)
veb8_delete :: proc "contextless" (t: ^VebTree, id: u16, x_in: i32) {
	if id == NIL_NODE do return
	n := &t.pool8[id]
	if n.min < 0 do return
	if n.min == n.max {
		if x_in == i32(n.min) {
			n.min = -1
			n.max = -1
		}
		return
	}
	x := x_in
	if x == i32(n.min) {
		first_c: i32 = -1
		if n.summary != NIL_NODE do first_c = i32(t.pool4[n.summary].min)
		if first_c < 0 {
			n.min = n.max
			return
		}
		x = (first_c << 4) | i32(t.pool4[n.cluster[first_c]].min)
		n.min = i16(x)
	}
	hi := x >> 4
	lo := x & 15
	cid := n.cluster[hi]
	if cid != NIL_NODE {
		veb4_delete(t, cid, lo)
		if t.pool4[cid].min < 0 {
			veb4_delete(t, n.summary, hi)
			if x == i32(n.max) {
				sum_max: i32 = -1
				if n.summary != NIL_NODE do sum_max = i32(t.pool4[n.summary].max)
				if sum_max < 0 {
					n.max = n.min
				} else {
					n.max = i16((sum_max << 4) | i32(t.pool4[n.cluster[sum_max]].max))
				}
			}
		} else if x == i32(n.max) {
			n.max = i16((hi << 4) | i32(t.pool4[cid].max))
		}
	}
}

// --- Veb16 (U = 65536, 256 clusters of Veb8 + Veb8 summary) ---

veb_minimum :: proc "contextless" (t: ^VebTree) -> i32 {
	return t.root.min
}

veb_maximum :: proc "contextless" (t: ^VebTree) -> i32 {
	return t.root.max
}

veb_member :: proc "contextless" (t: ^VebTree, x: i32) -> bool {
	if x < 0 || x >= 65536 || t.root.min < 0 do return false
	if x == t.root.min || x == t.root.max do return true
	return veb8_member(t, t.root.cluster[x >> 8], x & 255)
}

veb_insert :: proc "contextless" (t: ^VebTree, x_in: i32) {
	if x_in < 0 || x_in >= 65536 do return
	r := &t.root
	if r.min < 0 {
		r.min = x_in
		r.max = x_in
		return
	}
	x := x_in
	if x == r.min || x == r.max do return
	if x < r.min {
		tmp := r.min
		r.min = x
		x = tmp
	}
	hi := x >> 8
	lo := x & 255
	if r.cluster[hi] == NIL_NODE {
		r.cluster[hi] = alloc_veb8(t)
	}
	if r.summary == NIL_NODE {
		r.summary = alloc_veb8(t)
	}
	cid := r.cluster[hi]
	if t.pool8[cid].min < 0 {
		veb8_insert(t, r.summary, hi)
	}
	veb8_insert(t, cid, lo)
	if x > r.max {
		r.max = x
	}
}

veb_successor :: proc "contextless" (t: ^VebTree, x: i32) -> i32 {
	r := &t.root
	if r.min < 0 do return EMPTY_VAL
	if x < r.min do return r.min
	if x >= r.max do return EMPTY_VAL
	hi := x >> 8
	lo := x & 255
	cid := r.cluster[hi]
	max_low: i32 = -1
	if cid != NIL_NODE do max_low = i32(t.pool8[cid].max)
	if max_low >= 0 && lo < max_low {
		offset := veb8_succ(t, cid, lo)
		return (hi << 8) | offset
	}
	succ_cluster := veb8_succ(t, r.summary, hi)
	if succ_cluster < 0 do return EMPTY_VAL
	offset := i32(t.pool8[r.cluster[succ_cluster]].min)
	return (succ_cluster << 8) | offset
}

veb_predecessor :: proc "contextless" (t: ^VebTree, x: i32) -> i32 {
	r := &t.root
	if r.min < 0 do return EMPTY_VAL
	if x > r.max do return r.max
	if x <= r.min do return EMPTY_VAL
	hi := x >> 8
	lo := x & 255
	cid := r.cluster[hi]
	min_low: i32 = -1
	if cid != NIL_NODE do min_low = i32(t.pool8[cid].min)
	if min_low >= 0 && lo > min_low {
		offset := veb8_pred(t, cid, lo)
		return (hi << 8) | offset
	}
	pred_cluster := veb8_pred(t, r.summary, hi)
	if pred_cluster < 0 {
		if x > r.min do return r.min
		return EMPTY_VAL
	}
	offset := i32(t.pool8[r.cluster[pred_cluster]].max)
	return (pred_cluster << 8) | offset
}

veb_delete :: proc "contextless" (t: ^VebTree, x_in: i32) {
	r := &t.root
	if r.min < 0 || x_in < 0 || x_in >= 65536 do return
	if r.min == r.max {
		if x_in == r.min {
			r.min = EMPTY_VAL
			r.max = EMPTY_VAL
		}
		return
	}
	x := x_in
	if x == r.min {
		first_c: i32 = -1
		if r.summary != NIL_NODE do first_c = i32(t.pool8[r.summary].min)
		if first_c < 0 {
			r.min = r.max
			return
		}
		x = (first_c << 8) | i32(t.pool8[r.cluster[first_c]].min)
		r.min = x
	}
	hi := x >> 8
	lo := x & 255
	cid := r.cluster[hi]
	if cid != NIL_NODE {
		veb8_delete(t, cid, lo)
		if t.pool8[cid].min < 0 {
			veb8_delete(t, r.summary, hi)
			if x == r.max {
				sum_max: i32 = -1
				if r.summary != NIL_NODE do sum_max = i32(t.pool8[r.summary].max)
				if sum_max < 0 {
					r.max = r.min
				} else {
					r.max = (sum_max << 8) | i32(t.pool8[r.cluster[sum_max]].max)
				}
			}
		} else if x == r.max {
			r.max = (hi << 8) | i32(t.pool8[cid].max)
		}
	}
}
