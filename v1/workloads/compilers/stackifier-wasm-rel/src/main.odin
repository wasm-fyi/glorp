package main

g_orig_cfg: CFG
g_cfg:      CFG
g_st:       Stackifier
g_ast:      AstProgram
g_wasm:     WasmBuf
g_body:     WasmBuf

mix64 :: proc "contextless" (h: u64, v: u64) -> u64 {
	x := h ~ v
	x *= 0x100000001b3
	x ~= x >> 33
	x *= 0xff51afd7ed558ccd
	x ~= x >> 33
	return x
}

run_case :: proc "contextless" (digest: ^u64, seed_id: u64) -> u64 {
	// Evaluate original CFG across 4 input arguments
	args := [4]i32{0, 1, 7, 42}
	orig_vals: [4]i32
	for k in 0..<4 {
		v, tr, ok := exec_cfg(&g_orig_cfg, args[k])
		if !ok do return 1
		orig_vals[k] = v
		digest^ = mix64(digest^, u64(u32(v)))
		digest^ = mix64(digest^, tr)
	}

	// Run Stackifier (with irreducible splitting + loop-preserving RPO + block/loop tree)
	g_cfg = g_orig_cfg
	splits, ok := stackify_cfg(&g_st, &g_cfg, &g_ast)
	if !ok do return 2 + u64(splits) * 100

	// Verify AST semantic equivalence against original CFG on all inputs
	for k in 0..<4 {
		ast_v, aok := exec_ast(&g_cfg, &g_ast, args[k])
		if !aok do return 3
		if ast_v != orig_vals[k] {
			return 4
		}
	}

	// Emit valid Wasm MVP module and verify header + bytecode hash
	blocks, loops, whash := emit_wasm_module(&g_wasm, &g_body, &g_cfg, &g_ast)
	if g_wasm.len < 20 || g_wasm.data[0] != 0x00 || g_wasm.data[1] != 0x61 || g_wasm.data[2] != 0x73 || g_wasm.data[3] != 0x6d {
		return 5
	}

	digest^ = mix64(digest^, whash)
	digest^ = mix64(digest^, u64(splits) | (u64(blocks) << 16) | (u64(loops) << 32))
	digest^ = mix64(digest^, seed_id)
	return 0
}

@(export)
benchmark :: proc "c" () -> u64 {
	digest: u64 = 0xcbf29ce484222325

	// 1. Canonical Morgan irreducible two-entry loop
	build_irreducible_morgan(&g_orig_cfg)
	if err := run_case(&digest, 1); err != 0 do return 0xDEAD0000 + err

	// 2. Nested irreducible inside outer reducible loop
	build_nested_irreducible(&g_orig_cfg)
	if err := run_case(&digest, 2); err != 0 do return 0xDEAD0000 + err

	// 3. Procedural reducible & irreducible CFGs of scaling sizes (16..44 blocks)
	for trial in 0..<24 {
		seed := u64(0x9e3779b97f4a7c15) + u64(trial) * u64(0xbf58476d1ce4e5b9)
		n_blocks := i32(14 + (trial % 5) * 7)
		irred := (trial & 1) == 1
		build_procedural_cfg(&g_orig_cfg, seed, n_blocks, irred)
		if err := run_case(&digest, u64(100 + trial)); err != 0 {
			return 0xDEAD0000 + u64(trial) * 10000 + err
		}
	}

	return digest
}
