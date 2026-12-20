package main

import "base:intrinsics"

ARENA_CAP :: 65536
SCRATCH_CAP :: 16384

g_dom:     [ARENA_CAP]u8
g_cow:     [ARENA_CAP]u8
g_scratch: [SCRATCH_CAP]u8
g_valbuf:  [256]u8

fnv64_u64 :: #force_inline proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

xorshift32 :: #force_inline proc "contextless" (s: ^u32) -> u32 {
	x := s^
	x ~= x << 13
	x ~= x >> 17
	x ~= x << 5
	s^ = x
	return x
}

write_u32_dec :: proc "contextless" (buf: []u8, pos: ^u32, v: u32) -> []u8 {
	start := pos^
	if v == 0 {
		buf[pos^] = '0'
		pos^ += 1
		return buf[start:pos^]
	}
	tmp: [10]u8
	n := 0
	val := v
	for val > 0 {
		tmp[n] = u8('0' + (val % 10))
		n += 1
		val /= 10
	}
	for n > 0 {
		n -= 1
		buf[pos^] = tmp[n]
		pos^ += 1
	}
	return buf[start:pos^]
}

build_order_doc :: proc "contextless" (doc_idx: u32, rng: ^u32, dst: []u8, dst_pos: ^u32) -> u32 {
	spos: u32 = 0
	s := g_scratch[:]

	cities := [4]string{"Seattle", "Berlin", "Tokyo", "Austin"}
	tiers := [3]string{"gold", "platinum", "standard"}

	// Build customer.address sub-object
	city_s := transmute([]u8)cities[xorshift32(rng) & 3]
	city_off := write_str(s, &spos, city_s)
	zip_off := write_int(s, &spos, i64(98000 + (xorshift32(rng) % 999)))
	addr_fields := [2]ObjFieldInput{
		{key = transmute([]u8)string("zip"), val_off = zip_off, val_len = node_byte_size(s, zip_off)},
		{key = transmute([]u8)string("city"), val_off = city_off, val_len = node_byte_size(s, city_off)},
	}
	addr_off := build_object_node(s, &spos, s, addr_fields[:])

	// Build customer object
	cid_off := write_int(s, &spos, i64(10000 + doc_idx * 17))
	tier_s := transmute([]u8)tiers[doc_idx % 3]
	tier_off := write_str(s, &spos, tier_s)
	active_off := write_bool(s, &spos, (doc_idx & 1) == 0)
	cust_fields := [4]ObjFieldInput{
		{key = transmute([]u8)string("tier"), val_off = tier_off, val_len = node_byte_size(s, tier_off)},
		{key = transmute([]u8)string("address"), val_off = addr_off, val_len = node_byte_size(s, addr_off)},
		{key = transmute([]u8)string("id"), val_off = cid_off, val_len = node_byte_size(s, cid_off)},
		{key = transmute([]u8)string("active"), val_off = active_off, val_len = node_byte_size(s, active_off)},
	}
	cust_off := build_object_node(s, &spos, s, cust_fields[:])

	// Build items[6] array of objects
	item_elems: [6]ArrElemInput
	for k in u32(0) ..< 6 {
		r := xorshift32(rng)
		sku_buf: [16]u8
		sku_pos: u32 = 0
		sku_buf[0] = 'S'; sku_buf[1] = 'K'; sku_buf[2] = 'U'; sku_buf[3] = '-'
		sku_pos = 4
		_ = write_u32_dec(sku_buf[:], &sku_pos, 100 + ((r >> 4) % 900))
		sku_off := write_str(s, &spos, sku_buf[:sku_pos])
		qty_off := write_int(s, &spos, i64(1 + (r & 7)))
		price_off := write_int(s, &spos, i64(499 + ((r >> 8) % 5000)))
		disc_off := write_null(s, &spos)
		ifields := [4]ObjFieldInput{
			{key = transmute([]u8)string("qty"), val_off = qty_off, val_len = node_byte_size(s, qty_off)},
			{key = transmute([]u8)string("sku"), val_off = sku_off, val_len = node_byte_size(s, sku_off)},
			{key = transmute([]u8)string("price_cents"), val_off = price_off, val_len = node_byte_size(s, price_off)},
			{key = transmute([]u8)string("discount"), val_off = disc_off, val_len = node_byte_size(s, disc_off)},
		}
		item_off := build_object_node(s, &spos, s, ifields[:])
		item_elems[k] = ArrElemInput{val_off = item_off, val_len = node_byte_size(s, item_off)}
	}
	items_off := build_array_node(s, &spos, s, item_elems[:])

	// Build meta object with 12 keys to exercise O(log K) binary search
	shard_off := write_int(s, &spos, i64(doc_idx & 7))
	ver_off := write_int(s, &spos, 2)
	lat_off := write_int(s, &spos, i64(120 + (xorshift32(rng) & 511)))
	region_off := write_str(s, &spos, transmute([]u8)string("us-west-2"))
	flag_off := write_bool(s, &spos, true)
	meta_fields := [8]ObjFieldInput{
		{key = transmute([]u8)string("version"), val_off = ver_off, val_len = node_byte_size(s, ver_off)},
		{key = transmute([]u8)string("shard_id"), val_off = shard_off, val_len = node_byte_size(s, shard_off)},
		{key = transmute([]u8)string("latency_p99"), val_off = lat_off, val_len = node_byte_size(s, lat_off)},
		{key = transmute([]u8)string("region"), val_off = region_off, val_len = node_byte_size(s, region_off)},
		{key = transmute([]u8)string("canary"), val_off = flag_off, val_len = node_byte_size(s, flag_off)},
		{key = transmute([]u8)string("alpha"), val_off = ver_off, val_len = node_byte_size(s, ver_off)},
		{key = transmute([]u8)string("zeta"), val_off = shard_off, val_len = node_byte_size(s, shard_off)},
		{key = transmute([]u8)string("env"), val_off = region_off, val_len = node_byte_size(s, region_off)},
	}
	meta_off := build_object_node(s, &spos, s, meta_fields[:])

	// Root document object
	oid_off := write_int(s, &spos, i64(900000 + doc_idx))
	root_fields := [4]ObjFieldInput{
		{key = transmute([]u8)string("order_id"), val_off = oid_off, val_len = node_byte_size(s, oid_off)},
		{key = transmute([]u8)string("meta"), val_off = meta_off, val_len = node_byte_size(s, meta_off)},
		{key = transmute([]u8)string("items"), val_off = items_off, val_len = node_byte_size(s, items_off)},
		{key = transmute([]u8)string("customer"), val_off = cust_off, val_len = node_byte_size(s, cust_off)},
	}
	return build_object_node(dst, dst_pos, s, root_fields[:])
}

@(export)
benchmark :: proc "c" () -> u64 {
	rng: u32 = 0x77113355
	dom_pos: u32 = 0
	cow_pos: u32 = 0
	h: u64 = 14695981039346656037

	matches: [MAX_MATCHES]u32

	for d in u32(0) ..< 16 {
		root_off := build_order_doc(d, &rng, g_dom[:], &dom_pos)
		doc_size := node_byte_size(g_dom[:], root_off)
		h = fnv64_u64(h, u64(doc_size))

		// JSONPath 1: nested object lookup $.customer.address.city
		c1 := jsonpath_query(g_dom[:], root_off, transmute([]u8)string("$.customer.address.city"), matches[:])
		if c1 != 1 {
			intrinsics.trap()
		}
		h = hash_node_value(h, g_dom[:], matches[0])

		// JSONPath 2: array index + object key $.items[2].sku
		c2 := jsonpath_query(g_dom[:], root_off, transmute([]u8)string("$.items[2].sku"), matches[:])
		if c2 != 1 {
			intrinsics.trap()
		}
		h = hash_node_value(h, g_dom[:], matches[0])

		// JSONPath 3: wildcard projection $.items[*].price_cents
		c3 := jsonpath_query(g_dom[:], root_off, transmute([]u8)string("$.items[*].price_cents"), matches[:])
		if c3 != 6 {
			intrinsics.trap()
		}
		total_price: i64 = 0
		for i in 0 ..< c3 {
			total_price += get_i64(g_dom[:], matches[i] + 1)
		}
		h = fnv64_u64(h, u64(total_price))

		// CoW Patch 1: update existing nested field $.customer.address.city -> "Zurich"
		vpos: u32 = 0
		voff := write_str(g_valbuf[:], &vpos, transmute([]u8)string("Zurich"))
		vlen := node_byte_size(g_valbuf[:], voff)
		cow_root1, ok1 := jsonb_cow_patch(
			g_dom[:], root_off, transmute([]u8)string("$.customer.address.city"),
			g_valbuf[:], voff, vlen, g_cow[:], &cow_pos,
		)
		if !ok1 {
			intrinsics.trap()
		}

		// CoW Patch 2: update array item price $.items[2].price_cents -> 99999
		vpos = 0
		voff2 := write_int(g_valbuf[:], &vpos, 99999)
		vlen2 := node_byte_size(g_valbuf[:], voff2)
		cow_root2, ok2 := jsonb_cow_patch(
			g_cow[:], cow_root1, transmute([]u8)string("$.items[2].price_cents"),
			g_valbuf[:], voff2, vlen2, g_cow[:], &cow_pos,
		)
		if !ok2 {
			intrinsics.trap()
		}

		// CoW Patch 3: insert a brand-new sorted key $.meta.priority -> 42
		vpos = 0
		voff3 := write_int(g_valbuf[:], &vpos, 42)
		vlen3 := node_byte_size(g_valbuf[:], voff3)
		cow_root3, ok3 := jsonb_cow_patch(
			g_cow[:], cow_root2, transmute([]u8)string("$.meta.priority"),
			g_valbuf[:], voff3, vlen3, g_cow[:], &cow_pos,
		)
		if !ok3 {
			intrinsics.trap()
		}

		// Verify patched values in cow_root3
		p_cnt := jsonpath_query(g_cow[:], cow_root3, transmute([]u8)string("$.customer.address.city"), matches[:])
		if p_cnt != 1 {
			intrinsics.trap()
		}
		h = hash_node_value(h, g_cow[:], matches[0])

		p_cnt2 := jsonpath_query(g_cow[:], cow_root3, transmute([]u8)string("$.items[2].price_cents"), matches[:])
		if p_cnt2 != 1 || get_i64(g_cow[:], matches[0] + 1) != 99999 {
			intrinsics.trap()
		}

		p_cnt3 := jsonpath_query(g_cow[:], cow_root3, transmute([]u8)string("$.meta.priority"), matches[:])
		if p_cnt3 != 1 || get_i64(g_cow[:], matches[0] + 1) != 42 {
			intrinsics.trap()
		}

		// Verify original dom_root was untouched (does NOT have $.meta.priority)
		orig_pri := jsonpath_query(g_dom[:], root_off, transmute([]u8)string("$.meta.priority"), matches[:])
		if orig_pri != 0 {
			intrinsics.trap()
		}

		h = fnv64_u64(h, u64(node_byte_size(g_cow[:], cow_root3)))
	}

	h = fnv64_u64(h, u64(dom_pos))
	h = fnv64_u64(h, u64(cow_pos))
	return h
}
