package main

g_tree: VebTree
g_ref:  [1024]u64 // 65536-bit reference bitset for KAT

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

ref_set :: proc "contextless" (x: i32) {
	g_ref[x >> 6] |= u64(1) << u64(x & 63)
}

ref_clear :: proc "contextless" (x: i32) {
	g_ref[x >> 6] &= ~(u64(1) << u64(x & 63))
}

ref_has :: proc "contextless" (x: i32) -> bool {
	return (g_ref[x >> 6] & (u64(1) << u64(x & 63))) != 0
}

ref_succ :: proc "contextless" (x: i32) -> i32 {
	for k := x + 1; k < 65536; k += 1 {
		if ref_has(k) do return k
	}
	return EMPTY_VAL
}

ref_pred :: proc "contextless" (x: i32) -> i32 {
	for k := x - 1; k >= 0; k -= 1 {
		if ref_has(k) do return k
	}
	return EMPTY_VAL
}

verify_kat :: proc "contextless" () -> bool {
	veb_init(&g_tree)
	for i := 0; i < 1024; i += 1 {
		g_ref[i] = 0
	}

	// Edge cases in single cluster & across clusters
	init_keys := [?]i32{0, 1, 2, 3, 15, 16, 255, 256, 257, 65534, 65535}
	for k in init_keys {
		veb_insert(&g_tree, k)
		ref_set(k)
	}

	rng: u64 = 0x5EED1234ABCD0007
	for step := 0; step < 300; step += 1 {
		r := splitmix64(&rng)
		op := r % 5
		key := i32((r >> 8) & 0xFFFF)
		if op == 0 || op == 1 {
			veb_insert(&g_tree, key)
			ref_set(key)
		} else if op == 2 {
			// Delete an existing key or random key
			tgt := ref_succ(key - 1)
			if tgt < 0 do tgt = ref_pred(key + 1)
			if tgt >= 0 && (step & 1) == 0 {
				veb_delete(&g_tree, tgt)
				ref_clear(tgt)
			} else {
				veb_delete(&g_tree, key)
				ref_clear(key)
			}
		} else if op == 3 {
			if veb_member(&g_tree, key) != ref_has(key) do return false
			if veb_successor(&g_tree, key) != ref_succ(key) do return false
		} else {
			if veb_predecessor(&g_tree, key) != ref_pred(key) do return false
		}
	}

	// Check every remaining element via successor chain
	cur := veb_minimum(&g_tree)
	ref_c := ref_succ(-1)
	for cur >= 0 || ref_c >= 0 {
		if cur != ref_c do return false
		cur = veb_successor(&g_tree, cur)
		ref_c = ref_succ(ref_c)
	}
	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_kat() do return 0xDEAD0001

	veb_init(&g_tree)
	rng: u64 = 0x20261218BEEF0007

	// Populate ~4096 keys across 16-bit universe
	for i := 0; i < 4096; i += 1 {
		key := i32(splitmix64(&rng) & 0xFFFF)
		veb_insert(&g_tree, key)
	}

	acc: u64 = 14695981039346656037
	// Interleave inserts, deletes, member, successor, and predecessor queries
	for q := 0; q < 6000; q += 1 {
		r := splitmix64(&rng)
		op := r & 7
		key := i32((r >> 8) & 0xFFFF)
		if op == 0 {
			veb_insert(&g_tree, key)
		} else if op == 1 {
			s := veb_successor(&g_tree, key)
			if s >= 0 do veb_delete(&g_tree, s)
		} else if op == 2 {
			m := veb_member(&g_tree, key)
			acc = fnv1a64(acc, m ? 1 : 0)
		} else if op == 3 || op == 4 {
			s := veb_successor(&g_tree, key)
			acc = fnv1a64(acc, u64(u32(s)))
		} else {
			p := veb_predecessor(&g_tree, key)
			acc = fnv1a64(acc, u64(u32(p)))
		}
	}

	// Walk full sorted sequence via successor chain
	cur := veb_minimum(&g_tree)
	cnt: u64 = 0
	for cur >= 0 {
		acc = fnv1a64(acc, u64(u32(cur)))
		cnt += 1
		cur = veb_successor(&g_tree, cur)
	}
	acc = fnv1a64(acc, cnt)
	acc = fnv1a64(acc, u64(u32(veb_maximum(&g_tree))))
	return acc
}
