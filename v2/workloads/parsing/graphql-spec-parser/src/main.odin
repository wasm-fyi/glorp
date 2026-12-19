package main

fnv_u32 :: proc "contextless" (h: u64, v: u32) -> u64 {
	acc := h
	acc ~= u64(v & 0xFF);         acc *= 1099511628211
	acc ~= u64((v >> 8) & 0xFF);  acc *= 1099511628211
	acc ~= u64((v >> 16) & 0xFF); acc *= 1099511628211
	acc ~= u64((v >> 24) & 0xFF); acc *= 1099511628211
	return acc
}

fnv_u64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	acc := h
	for s: u32 = 0; s < 64; s += 8 {
		acc ~= (v >> s) & 0xFF
		acc *= 1099511628211
	}
	return acc
}

fnv_bytes :: proc "contextless" (h: u64, data: []u8) -> u64 {
	acc := h
	for i := 0; i < len(data); i += 1 {
		acc ~= u64(data[i])
		acc *= 1099511628211
	}
	return acc
}

hash_doc :: proc "contextless" (h_in: u64, lex: ^Lexer_State, doc: ^Doc_Arena, vres: ^Val_Result) -> u64 {
	h := h_in
	h = fnv_u32(h, lex.token_count)
	h = fnv_u32(h, lex.errors)
	h = fnv_u32(h, lex.block_str_count)
	h = fnv_u32(h, lex.dedent_bytes_cut)
	h = fnv_u32(h, u32(doc.def_count))
	h = fnv_u32(h, u32(doc.sel_count))
	h = fnv_u32(h, u32(doc.var_count))
	h = fnv_u32(h, u32(doc.type_count))
	h = fnv_u32(h, u32(doc.dir_count))
	h = fnv_u32(h, u32(doc.val_count))
	h = fnv_u32(h, u32(doc.fdef_count))
	h = fnv_u32(h, doc.parse_errors)

	for i: u32 = 0; i < lex.token_count; i += 1 {
		tok := lex.tokens[i]
		h = fnv_u32(h, u32(tok.kind) | (tok.line << 8))
		if tok.kind == .Block_String || tok.kind == .String_Value {
			h = fnv_bytes(h, span_slice(lex, tok.span))
		} else if tok.kind == .Int_Value {
			h = fnv_u64(h, u64(tok.int_val))
		}
	}

	for i: i32 = 0; i < doc.def_count; i += 1 {
		d := doc.defs[i]
		h = fnv_u32(h, u32(d.kind) | (u32(d.vars_count) << 8) | (u32(d.sels_count) << 16))
		h = fnv_u32(h, transmute(u32)d.dir_locs)
	}

	for i: i32 = 0; i < doc.sel_count; i += 1 {
		s := doc.selections[i]
		h = fnv_u32(h, u32(s.kind) | (u32(s.args_count) << 8) | (u32(s.dirs_count) << 16) | (u32(s.sels_count) << 24))
	}

	if vres != nil {
		h = fnv_u32(h, transmute(u32)vres.err_flags)
		h = fnv_u32(h, vres.err_count)
		h = fnv_u32(h, vres.dirs_checked)
		h = fnv_u32(h, vres.fields_checked)
		h = fnv_u32(h, vres.vars_checked)
		h = fnv_u32(h, vres.frags_checked)
		h = fnv_u32(h, vres.ifaces_checked)
	}
	return h
}

run_graphql_kat :: proc "contextless" () -> u64 {
	// 1. Block-string dedent spec §2.9.4 KAT
	block_kat :: `"""
    Hello,
      World!

    Yours,
      GraphQL.
  """`
	lex_graphql(&g_lex, block_kat)
	if g_lex.errors != 0 || g_lex.token_count < 2 || g_lex.tokens[0].kind != .Block_String {
		return 0xDEAD0001
	}
	expected_dedent :: "Hello,\n  World!\n\nYours,\n  GraphQL."
	if !span_eq_str(&g_lex, g_lex.tokens[0].span, expected_dedent) {
		return 0xDEAD0002
	}

	// 2. Parse & validate full SDL schema (must have 0 lex/parse/validation errors)
	lex_graphql(&g_schema_lex, GRAPHQL_SCHEMA_SDL)
	if g_schema_lex.errors != 0 || g_schema_lex.simd_skips == 0 {
		return 0xDEAD0003
	}
	parse_document(&g_schema_lex, &g_schema_doc)
	if g_schema_doc.parse_errors != 0 {
		return 0xDEAD0004
	}
	sres: Val_Result
	build_schema_index(&g_schema_idx, &g_schema_lex, &g_schema_doc, &sres)
	if sres.err_count != 0 || sres.ifaces_checked < 4 {
		return 0xDEAD0005
	}

	// 3. Negative KAT: Fragment cycle + undefined variable + unused variable MUST be caught
	lex_graphql(&g_lex, KAT_BAD_CYCLE_AND_VAR)
	parse_document(&g_lex, &g_exec_doc)
	if g_exec_doc.parse_errors != 0 {
		return 0xDEAD0006
	}
	vres1: Val_Result
	validate_executable_doc(&g_schema_idx, &g_lex, &g_exec_doc, &vres1)
	if !(.FRAGMENT_CYCLE in vres1.err_flags) || !(.UNDEFINED_VARIABLE in vres1.err_flags) || !(.UNUSED_VARIABLE in vres1.err_flags) {
		return 0xDEAD0007
	}

	// 4. Negative KAT: Invalid directive location (@deprecated on FIELD), duplicate non-repeatable @skip, unknown field
	lex_graphql(&g_lex, KAT_BAD_DIRECTIVES_AND_FIELD)
	parse_document(&g_lex, &g_exec_doc)
	if g_exec_doc.parse_errors != 0 {
		return 0xDEAD0008
	}
	vres2: Val_Result
	validate_executable_doc(&g_schema_idx, &g_lex, &g_exec_doc, &vres2)
	if !(.INVALID_DIR_LOCATION in vres2.err_flags) || !(.DUPLICATE_NON_REP_DIR in vres2.err_flags) || !(.UNKNOWN_FIELD in vres2.err_flags) {
		return 0xDEAD0009
	}

	return 0
}

@(export)
benchmark :: proc "c" () -> u64 {
	if err := run_graphql_kat(); err != 0 {
		return err
	}

	h: u64 = 14695981039346656037

	// 1. Parse and validate the full SDL schema twice and hash AST + schema validation
	for pass := 0; pass < 2; pass += 1 {
		lex_graphql(&g_schema_lex, GRAPHQL_SCHEMA_SDL)
		parse_document(&g_schema_lex, &g_schema_doc)
		sres: Val_Result
		build_schema_index(&g_schema_idx, &g_schema_lex, &g_schema_doc, &sres)
		if g_schema_lex.errors != 0 || g_schema_doc.parse_errors != 0 || sres.err_count != 0 {
			return 0xDEAD0010
		}
		h = hash_doc(h, &g_schema_lex, &g_schema_doc, &sres)
	}

	// 2. Parse and strictly validate all 5 real-world executable GraphQL documents
	exec_docs := [5]string{
		EXEC_QUERY_1,
		EXEC_QUERY_2,
		EXEC_MUTATION_3,
		EXEC_SUBSCRIPTION_4,
		EXEC_SHORTHAND_5,
	}
	for pass := 0; pass < 3; pass += 1 {
		for qi := 0; qi < len(exec_docs); qi += 1 {
			lex_graphql(&g_lex, exec_docs[qi])
			parse_document(&g_lex, &g_exec_doc)
			vres: Val_Result
			validate_executable_doc(&g_schema_idx, &g_lex, &g_exec_doc, &vres)
			if g_lex.errors != 0 || g_exec_doc.parse_errors != 0 || vres.err_count != 0 {
				return 0xDEAD0020 | u64(qi)
			}
			h = hash_doc(h, &g_lex, &g_exec_doc, &vres)
		}
	}

	// 3. Parse and validate 16 procedurally synthesized GraphQL query variants
	for v: u32 = 0; v < 16; v += 1 {
		qsrc := build_procedural_query(v)
		lex_graphql(&g_lex, qsrc)
		parse_document(&g_lex, &g_exec_doc)
		vres: Val_Result
		validate_executable_doc(&g_schema_idx, &g_lex, &g_exec_doc, &vres)
		if g_lex.errors != 0 || g_exec_doc.parse_errors != 0 || vres.err_count != 0 {
			return 0xDEAD0040 | u64(v)
		}
		h = hash_doc(h, &g_lex, &g_exec_doc, &vres)
	}

	return h
}
