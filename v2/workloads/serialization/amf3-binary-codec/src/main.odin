package main

g_arena_src: AmfArena
g_arena_dec: AmfArena
g_tables:    CodecTables
g_wire_a:    [MAX_WIRE]u8
g_wire_b:    [MAX_WIRE]u8
g_visited:   [MAX_VALUES]u8

verify_kat :: proc "contextless" () -> u64 {
	// 1. Canonical U29 boundary wire encoding checks
	u29_cases := [6]i32{0, 127, 128, 16383, 16384, -1}
	exp_lens  := [6]u32{1, 1, 2, 2, 3, 4}
	tmp: [8]u8
	for i := 0; i < 6; i += 1 {
		wp: u32 = 0
		if !write_u29(tmp[:], &wp, u32(u29_cases[i])) || wp != exp_lens[i] {
			return 0xDEAD0001
		}
		rp: u32 = 0
		got, ok := read_u29(tmp[:], &rp)
		if !ok || rp != wp || u29_to_i29(got) != u29_cases[i] {
			return 0xDEAD0002
		}
	}

	// 2. Hand-crafted AMF3 wire vector: U29(-1) = 0x04 FF FF FF FF
	wire_neg1 := [5]u8{AMF3_INTEGER, 0xFF, 0xFF, 0xFF, 0xFF}
	arena_reset(&g_arena_dec)
	tables_reset(&g_tables)
	pos: u32 = 0
	vid, ok := decode_value(&g_arena_dec, &g_tables, wire_neg1[:], &pos)
	if !ok || pos != 5 || g_arena_dec.values[vid].kind != AMF3_INTEGER || g_arena_dec.values[vid].int_val != -1 {
		return 0xDEAD0003
	}

	// 3. Hand-crafted string reference table reuse: Array [ "foo", "foo" ]
	wire_str_ref := [10]u8{
		AMF3_ARRAY, 0x05, // 2 dense elements
		0x01,             // end associative keys
		AMF3_STRING, 0x07, 'f', 'o', 'o', // inline len 3
		AMF3_STRING, 0x00,                // string ref #0!
	}
	arena_reset(&g_arena_dec)
	tables_reset(&g_tables)
	pos = 0
	arr_id, ok2 := decode_value(&g_arena_dec, &g_tables, wire_str_ref[:], &pos)
	if !ok2 || pos != 10 || g_arena_dec.values[arr_id].elem_count != 2 {
		return 0xDEAD0004
	}
	e0 := g_arena_dec.val_elems[g_arena_dec.values[arr_id].elem_start + 0]
	e1 := g_arena_dec.val_elems[g_arena_dec.values[arr_id].elem_start + 1]
	if !slice_eq(&g_arena_dec, g_arena_dec.values[e0].str_val, g_arena_dec.values[e1].str_val) {
		return 0xDEAD0005
	}

	return 0
}

@(export)
benchmark :: proc "c" () -> u64 {
	if err := verify_kat(); err != 0 {
		return err
	}

	h: u64 = 0xcbf29ce484222325

	for round := 0; round < 16; round += 1 {
		arena_reset(&g_arena_src)
		root := build_cyclic_rpc_graph(&g_arena_src)

		// Encode -> wire A
		tables_reset(&g_tables)
		len_a: u32 = 0
		if !encode_value(&g_arena_src, &g_tables, root, g_wire_a[:], &len_a) {
			return 0xDEAD0010
		}
		h = mix64(h, u64(len_a))
		h = mix64(h, u64(g_tables.num_str_refs))
		h = mix64(h, u64(g_tables.num_trait_refs))
		h = mix64(h, u64(g_tables.num_obj_refs))

		// Decode wire A -> arena_dec
		arena_reset(&g_arena_dec)
		tables_reset(&g_tables)
		rpos: u32 = 0
		dec_root, ok := decode_value(&g_arena_dec, &g_tables, g_wire_a[:len_a], &rpos)
		if !ok || rpos != len_a {
			return 0xDEAD0011
		}

		// Re-encode decoded graph -> wire B and verify byte-for-byte identity via SIMD128!
		tables_reset(&g_tables)
		len_b: u32 = 0
		if !encode_value(&g_arena_dec, &g_tables, dec_root, g_wire_b[:], &len_b) {
			return 0xDEAD0012
		}
		if len_a != len_b || !simd_bytes_equal(g_wire_a[:len_a], g_wire_b[:len_b]) {
			return 0xDEAD0013
		}

		for i := 0; i < MAX_VALUES; i += 1 { g_visited[i] = 0 }
		h = mix64(h, digest_value(&g_arena_dec, dec_root, &g_visited, 0))
		for i: u32 = 0; i < len_a; i += 8 {
			h = mix64(h, u64(g_wire_a[i]))
		}
	}

	return h
}
