package main

mix64 :: #force_inline proc "contextless" (h_in, v: u64) -> u64 {
	h := h_in ~ v
	h *= 1099511628211
	return h
}

count_kind :: proc "contextless" (a: ^DocArena, kind: NodeKind) -> i32 {
	cnt: i32 = 0
	for i: i32 = 0; i < a.node_count; i += 1 {
		if a.nodes[i].kind == kind {
			cnt += 1
		}
	}
	return cnt
}

hash_ast :: proc "contextless" (a: ^DocArena, doc_id: i32) -> u64 {
	h: u64 = 14695981039346656037
	// DFS pre-order traversal of AST tree
	var_stack: [MAX_NODES]i32
	sp: i32 = 0
	var_stack[sp] = doc_id
	sp += 1
	for sp > 0 {
		sp -= 1
		id := var_stack[sp]
		n := &a.nodes[id]
		h = mix64(h, (u64(n.kind) << 48) | (u64(n.flags) << 40) | (u64(n.level) << 24) | u64(n.aux_hash & 0xFFFFFF))
		if n.text_len > 0 {
			h = mix64(h, u64(fnv32_bytes(a.text_buf[n.text_start : n.text_start + n.text_len])))
		}
		// Push children in reverse so first_child is visited first
		c := n.last_child
		for c >= 0 && sp < MAX_NODES {
			var_stack[sp] = c
			sp += 1
			c = a.nodes[c].prev_sibling
		}
	}
	return h
}

@(export)
benchmark :: proc "c" () -> u64 {
	// KAT 1: CommonMark spec block + inline emphasis verification
	doc1 := parse_blocks(&g_arena, transmute([]u8)string(KAT_DOC_1))
	parse_all_inlines(&g_arena)

	if count_kind(&g_arena, .BlockQuote) < 1 ||
	   count_kind(&g_arena, .Heading) != 2 ||
	   count_kind(&g_arena, .CodeBlock) != 1 ||
	   count_kind(&g_arena, .ThematicBreak) != 1 ||
	   count_kind(&g_arena, .Link) != 1 ||
	   count_kind(&g_arena, .Image) != 1 {
		return 0xDEAD0001
	}
	if count_kind(&g_arena, .Emph) < 4 || count_kind(&g_arena, .Strong) < 3 {
		return 0xDEAD0002
	}

	checksum := hash_ast(&g_arena, doc1)

	// Corpus iterations
	docs := [3]string{KAT_DOC_1, CORPUS_DOC_A, CORPUS_DOC_B}
	for round := 0; round < 24; round += 1 {
		src := docs[round % 3]
		doc := parse_blocks(&g_arena, transmute([]u8)src)
		parse_all_inlines(&g_arena)
		checksum = mix64(checksum, hash_ast(&g_arena, doc))
		checksum = mix64(checksum, u64(g_arena.node_count) ~ (u64(g_arena.text_len) << 16))
	}

	return checksum
}
