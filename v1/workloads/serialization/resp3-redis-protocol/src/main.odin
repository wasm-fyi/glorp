package main

g_build_arena: Resp_Arena
g_parse_arena: Resp_Arena
g_parser: Resp_Parser
g_wire_a: [32768]u8
g_wire_b: [32768]u8

fnv1a64_bytes :: proc "contextless" (h: u64, data: []u8) -> u64 {
	acc := h
	for b in data {
		acc ~= u64(b)
		acc *= 0x100000001b3
	}
	return acc
}

splitmix64 :: proc "contextless" (state: ^u64) -> u64 {
	state^ += 0x9e3779b97f4a7c15
	z := state^
	z = (z ~ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ~ (z >> 27)) * 0x94d049bb133111eb
	return z ~ (z >> 31)
}

bytes_eq :: proc "contextless" (a, b: []u8) -> bool {
	if len(a) != len(b) do return false
	for i in 0..<len(a) {
		if a[i] != b[i] do return false
	}
	return true
}

write_u32_ascii :: proc "contextless" (buf: []u8, v: u32) -> []u8 {
	if v == 0 {
		buf[0] = '0'
		return buf[:1]
	}
	tmp: [16]u8
	x := v
	n := 0
	for x > 0 {
		tmp[n] = u8('0' + (x % 10))
		x /= 10
		n += 1
	}
	for i in 0..<n {
		buf[i] = tmp[n - 1 - i]
	}
	return buf[:n]
}

parse_chunked :: proc "contextless" (p: ^Resp_Parser, a: ^Resp_Arena, wire: []u8, step: int) -> bool {
	arena_reset(a)
	parser_init(p, a)
	pos := 0
	for pos < len(wire) {
		end := pos + step
		if end > len(wire) do end = len(wire)
		st, consumed := parser_feed(p, wire[pos:end])
		pos += consumed
		if st == .Failed do return false
		if st == .Complete {
			return pos == len(wire)
		}
	}
	return false
}

verify_canonical_vectors :: proc "contextless" () -> bool {
	// 1. RESP3 Attribute + Map + Verbatim + BigNumber + Double + Set + Push
	raw := transmute([]u8)string(
		"|1\r\n+key-popularity\r\n%2\r\n$3\r\nfoo\r\n,0.5\r\n$3\r\nbar\r\n,inf\r\n" +
		">4\r\n+pubsub\r\n$7\r\nchannel\r\n=15\r\nmkd:# Hi\r\n*body\r\n(3492890328409238509324850943850943825024385\r\n",
	)
	if !parse_chunked(&g_parser, &g_parse_arena, raw, 3) do return false
	w := Writer{buf = g_wire_a[:]}
	serialize_frame(&g_parse_arena, u32(g_parser.root_idx), &w, 0)
	if w.err || !bytes_eq(g_wire_a[:w.pos], raw) do return false

	// 2. RESP2 legacy null bulk & null array compatibility
	resp2 := transmute([]u8)string("*3\r\n$-1\r\n*-1\r\n#t\r\n")
	if !parse_chunked(&g_parser, &g_parse_arena, resp2, 1) do return false
	root := &g_parse_arena.nodes[u32(g_parser.root_idx)]
	if root.kind != .Array || root.child_len != 3 do return false
	c0 := g_parse_arena.children[root.child_off + 0]
	c1 := g_parse_arena.children[root.child_off + 1]
	c2 := g_parse_arena.children[root.child_off + 2]
	if g_parse_arena.nodes[c0].kind != .Null do return false
	if g_parse_arena.nodes[c1].kind != .Null do return false
	if g_parse_arena.nodes[c2].kind != .Boolean || !g_parse_arena.nodes[c2].bool_val do return false

	// 3. Reject malformed frames (bad bool, bad verbatim separator, truncated bulk CRLF, bad bignum)
	bad1 := transmute([]u8)string("#x\r\n")
	if parse_chunked(&g_parser, &g_parse_arena, bad1, 1) do return false
	bad2 := transmute([]u8)string("=5\r\ntxt;a\r\n")
	if parse_chunked(&g_parser, &g_parse_arena, bad2, 2) do return false
	bad3 := transmute([]u8)string("$3\r\nabcXY")
	if parse_chunked(&g_parser, &g_parse_arena, bad3, 2) do return false
	bad4 := transmute([]u8)string("(123abc\r\n")
	if parse_chunked(&g_parser, &g_parse_arena, bad4, 2) do return false
	bad5 := transmute([]u8)string(",1.2.3\r\n")
	if parse_chunked(&g_parser, &g_parse_arena, bad5, 2) do return false

	return true
}

build_workload_frame :: proc "contextless" (a: ^Resp_Arena, seed: ^u64, round: int) -> (u32, bool) {
	arena_reset(a)
	ascii_tmp: [16]u8
	key_buf: [64]u8
	val_buf: [160]u8
	num_buf: [48]u8

	// Outer Push frame: >4 [ "telemetry", Map(entries), Set(tags), Attribute+Verbatim ]
	root, ok := make_container(a, .Push, 4)
	if !ok do return 0, false

	tag_s, ok1 := make_simple(a, .Simple_String, transmute([]u8)string("telemetry"))
	if !ok1 do return 0, false
	a.children[a.nodes[root].child_off + 0] = tag_s

	// Child 1: Map with 6-10 entries
	map_count := u32(6 + (round % 5))
	mp, okm := make_container(a, .Map, map_count)
	if !okm do return 0, false
	a.children[a.nodes[root].child_off + 1] = mp

	for k in 0..<map_count {
		r := splitmix64(seed)
		klen := 8 + int(r % 16)
		for j in 0..<klen {
			ch := ((r >> u32((j % 7) * 5)) + u64(j + round)) % 26
			key_buf[j] = u8('a' + ch)
		}
		knode, okk := make_simple(a, .Bulk_String, key_buf[:klen])
		if !okk do return 0, false
		a.children[a.nodes[mp].child_off + k * 2] = knode

		vnode: u32
		okv := false
		switch k % 6 {
		case 0:
			iv := i64(i32(u32(r))) * 17 - i64(round * 991)
			vnode, okv = make_int(a, iv)
		case 1:
			vlen := 12 + int((r >> 8) % 64)
			for j in 0..<vlen {
				if j % 11 == 5 {
					val_buf[j] = '\r'
				} else if j % 11 == 6 {
					val_buf[j] = '\n'
				} else {
					ch := ((r >> u32((j % 5) * 6)) + u64(j)) % 26
					val_buf[j] = u8('A' + ch)
				}
			}
			vnode, okv = make_simple(a, .Bulk_String, val_buf[:vlen])
		case 2:
			vnode, okv = make_bool(a, (r & 1) == 0)
		case 3:
			// Double string e.g. "-123.45" or "inf"
			if (r & 7) == 0 {
				vnode, okv = make_simple(a, .Double, transmute([]u8)string("-inf"))
			} else {
				whole := write_u32_ascii(ascii_tmp[:], u32((r >> 4) % 99999))
				pos := 0
				if (r & 2) != 0 {
					val_buf[pos] = '-'
					pos += 1
				}
				for b in whole {
					val_buf[pos] = b
					pos += 1
				}
				val_buf[pos] = '.'
				pos += 1
				frac := write_u32_ascii(ascii_tmp[:], u32(100 + ((r >> 16) % 900)))
				for b in frac {
					val_buf[pos] = b
					pos += 1
				}
				vnode, okv = make_simple(a, .Double, val_buf[:pos])
			}
		case 4:
			// BigNumber (31 digits)
			nb_pos := 0
			if (r & 4) != 0 {
				num_buf[nb_pos] = '-'
				nb_pos += 1
			}
			num_buf[nb_pos] = u8('1' + ((r >> 3) % 9))
			nb_pos += 1
			for d in 0..<30 {
				digit := ((r >> u32((d % 8) * 4)) + u64(d + round)) % 10
				num_buf[nb_pos] = u8('0' + digit)
				nb_pos += 1
			}
			vnode, okv = make_simple(a, .Big_Number, num_buf[:nb_pos])
		case 5:
			// Nested Array [Integer, Null, BulkError]
			arr, oka := make_container(a, .Array, 3)
			if !oka do return 0, false
			e0, oe0 := make_int(a, i64(round * 100 + int(k)))
			e1, oe1 := make_null(a)
			e2, oe2 := make_simple(a, .Bulk_Error, transmute([]u8)string("ERRMOVED 3999 127.0.0.1:6381"))
			if !oe0 || !oe1 || !oe2 do return 0, false
			a.children[a.nodes[arr].child_off + 0] = e0
			a.children[a.nodes[arr].child_off + 1] = e1
			a.children[a.nodes[arr].child_off + 2] = e2
			vnode = arr
			okv = true
		}
		if !okv do return 0, false
		a.children[a.nodes[mp].child_off + k * 2 + 1] = vnode
	}

	// Child 2: Set of 5 bulk strings
	set_node, oks := make_container(a, .Set, 5)
	if !oks do return 0, false
	a.children[a.nodes[root].child_off + 2] = set_node
	for s in 0..<5 {
		r := splitmix64(seed)
		sl := 6 + int(r % 12)
		for j in 0..<sl {
			digit := ((r >> u32((j % 6) * 4)) + u64(j)) % 10
			val_buf[j] = u8('0' + digit)
		}
		sn, oksn := make_simple(a, .Bulk_String, val_buf[:sl])
		if !oksn do return 0, false
		a.children[a.nodes[set_node].child_off + u32(s)] = sn
	}

	// Child 3: Verbatim string with attached Attribute metadata
	r_v := splitmix64(seed)
	vlen := 24 + int(r_v % 48)
	for j in 0..<vlen {
		ch := ((r_v >> u32((j % 7) * 5)) + u64(j)) % 26
		val_buf[j] = u8('a' + ch)
	}
	enc := [3]u8{'t', 'x', 't'} if (round % 2 == 0) else [3]u8{'m', 'k', 'd'}
	vstr, okvs := make_verbatim(a, enc, val_buf[:vlen])
	if !okvs do return 0, false

	attr, okat := make_container(a, .Attribute, 2)
	if !okat do return 0, false
	ak0, okak0 := make_simple(a, .Simple_String, transmute([]u8)string("ttl"))
	av0, okav0 := make_int(a, i64(1000 + round * 17))
	ak1, okak1 := make_simple(a, .Simple_String, transmute([]u8)string("epoch"))
	av1, okav1 := make_int(a, i64(r_v & 0xffff))
	if !okak0 || !okav0 || !okak1 || !okav1 do return 0, false
	a.children[a.nodes[attr].child_off + 0] = ak0
	a.children[a.nodes[attr].child_off + 1] = av0
	a.children[a.nodes[attr].child_off + 2] = ak1
	a.children[a.nodes[attr].child_off + 3] = av1
	a.nodes[vstr].attr_node = i32(attr)

	a.children[a.nodes[root].child_off + 3] = vstr
	return root, true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_canonical_vectors() do return 0

	checksum: u64 = 0xcbf29ce484222325
	seed: u64 = 0x52455350335f5631
	chunk_steps := [6]int{1, 2, 3, 5, 11, 29}

	for round in 0..<96 {
		root, ok := build_workload_frame(&g_build_arena, &seed, round)
		if !ok do return 0

		wa := Writer{buf = g_wire_a[:]}
		serialize_frame(&g_build_arena, root, &wa, 0)
		if wa.err do return 0

		step := chunk_steps[round % len(chunk_steps)]
		if !parse_chunked(&g_parser, &g_parse_arena, g_wire_a[:wa.pos], step) do return 0

		wb := Writer{buf = g_wire_b[:]}
		serialize_frame(&g_parse_arena, u32(g_parser.root_idx), &wb, 0)
		if wb.err || !bytes_eq(g_wire_a[:wa.pos], g_wire_b[:wb.pos]) do return 0

		checksum = fnv1a64_bytes(checksum, g_wire_b[:wb.pos])
		checksum ~= u64(g_parse_arena.node_count) << u32(round & 15)
		checksum *= 0x100000001b3
	}

	return checksum
}
