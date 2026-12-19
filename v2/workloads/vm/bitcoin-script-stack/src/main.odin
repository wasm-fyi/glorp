package main

g_sb: ScriptBuilder

fnv1a64 :: proc "contextless" (h_in: u64, v: u64) -> u64 {
	h := h_in
	for s: u32 = 0; s < 64; s += 8 {
		h ~= (v >> s) & 0xff
		h *= 1099511628211
	}
	return h
}

verify_kat :: proc "contextless" () -> u64 {
	pk1, pk2, pk3: [32]u8
	make_pubkey(0x11, &pk1)
	make_pubkey(0x22, &pk2)
	make_pubkey(0x33, &pk3)

	preimage := [32]u8{
		0xaa, 0xbb, 0xcc, 0xdd, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12,
		13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28,
	}
	digest: [32]u8
	sha256_digest(preimage[:], &digest)

	build_htlc_script(&g_sb, digest[:], pk1[:], 144, pk2[:])
	tx := make_tx(850_000, 150, 0x77)

	// Path A: Claim with preimage + sig1 + [1] (IF branch)
	sig1: [64]u8
	tapscript_sign_deterministic(0x41, pk1[:], tx.tx_sighash, sig1[:])
	one := [1]u8{1}
	w_claim := [4]StackElem{
		make_elem(sig1[:]),
		make_elem(preimage[:]),
		make_elem(one[:]),
		{},
	}
	r_claim := exec_tapscript(g_sb.buf[:g_sb.len], w_claim[:3], &tx)
	if r_claim.err != .OK { return 0xDEAD0001 }

	// Path B: Refund with sig2 + [] (ELSE branch) after CSV delay 144 <= seq 150
	sig2: [64]u8
	tapscript_sign_deterministic(0x42, pk2[:], tx.tx_sighash, sig2[:])
	w_refund := [2]StackElem{
		make_elem(sig2[:]),
		make_elem(nil),
	}
	r_refund := exec_tapscript(g_sb.buf[:g_sb.len], w_refund[:], &tx)
	if r_refund.err != .OK { return 0xDEAD0002 }

	// Path C: CSV unsatisfied (seq 100 < 144) must fail
	tx_early := make_tx(850_000, 100, 0x77)
	r_early := exec_tapscript(g_sb.buf[:g_sb.len], w_refund[:], &tx_early)
	if r_early.err != .UNSATISFIED_LOCKTIME { return 0xDEAD0003 }

	// Path D: Disabled opcode inside unexecuted IF branch must still fail
	bad_script := [6]u8{OP_0, OP_IF, OP_CAT, OP_ENDIF, OP_1, OP_NOP}
	r_bad := exec_tapscript(bad_script[:], nil, &tx)
	if r_bad.err != .DISABLED_OPCODE { return 0xDEAD0004 }

	// Path E: Non-minimal push (0x01 0x05 instead of OP_5) must fail MINIMALDATA
	nonmin := [3]u8{0x01, 0x05, OP_1}
	r_nm := exec_tapscript(nonmin[:], nil, &tx)
	if r_nm.err != .MINIMALDATA { return 0xDEAD0005 }

	// Path F: Cleanstack violation (2 elements left on stack)
	dirty := [2]u8{OP_1, OP_1}
	r_dirty := exec_tapscript(dirty[:], nil, &tx)
	if r_dirty.err != .CLEANSTACK { return 0xDEAD0006 }

	return 0
}

@(export)
benchmark :: proc "c" () -> u64 {
	if err := verify_kat(); err != 0 {
		return err
	}

	h: u64 = 14695981039346656037
	pk1, pk2, pk3: [32]u8
	preimage, digest: [32]u8
	sig1, sig2, sig3: [64]u8

	for round in 0 ..< 16 {
		seed := u8(round * 19 + 3)
		make_pubkey(seed, &pk1)
		make_pubkey(seed + 1, &pk2)
		make_pubkey(seed + 2, &pk3)
		for i in 0 ..< 32 {
			preimage[i] = seed ~ u8(i * 7 + round)
		}
		sha256_digest(preimage[:], &digest)
		tx := make_tx(u32(840_000 + round * 10), u32(144 + round), seed)

		// 1. HTLC claim & refund
		build_htlc_script(&g_sb, digest[:], pk1[:], 144, pk2[:])
		tapscript_sign_deterministic(seed + 10, pk1[:], tx.tx_sighash, sig1[:])
		one := [1]u8{1}
		w1 := [3]StackElem{make_elem(sig1[:]), make_elem(preimage[:]), make_elem(one[:])}
		res1 := exec_tapscript(g_sb.buf[:g_sb.len], w1[:], &tx)
		h = fnv1a64(h, u64(res1.err))
		h = fnv1a64(h, u64(res1.ops_executed))
		h = fnv1a64(h, res1.top_hash)

		// 2. Tapscript 2-of-3 OP_CHECKSIGADD with empty sig for signer 2
		build_tapscript_2of3(&g_sb, pk1[:], pk2[:], pk3[:], 840_000)
		tapscript_sign_deterministic(seed + 20, pk1[:], tx.tx_sighash, sig1[:])
		tapscript_sign_deterministic(seed + 30, pk3[:], tx.tx_sighash, sig3[:])
		w2 := [3]StackElem{make_elem(sig3[:]), make_elem(nil), make_elem(sig1[:])}
		res2 := exec_tapscript(g_sb.buf[:g_sb.len], w2[:], &tx)
		h = fnv1a64(h, u64(res2.err))
		h = fnv1a64(h, u64(res2.ops_executed))
		h = fnv1a64(h, res2.top_hash)

		// 3. Math + AltStack + ScriptNum script
		build_math_altstack_script(&g_sb)
		n0, n1, n2: [8]u8
		l0 := encode_scriptnum(i64(round * 13 - 25), n0[:])
		l1 := encode_scriptnum(i64(round * 7 + 19), n1[:])
		l2 := encode_scriptnum(i64(round - 4), n2[:])
		w3 := [3]StackElem{make_elem(n0[:l0]), make_elem(n1[:l1]), make_elem(n2[:l2])}
		res3 := exec_tapscript(g_sb.buf[:g_sb.len], w3[:], &tx)
		h = fnv1a64(h, u64(res3.err))
		h = fnv1a64(h, u64(res3.ops_executed))
		h = fnv1a64(h, res3.top_hash)

		// 4. 64-byte OP_EQUALVERIFY script exercising 4x16B simd128 vector equality
		blob: [64]u8
		for i in 0 ..< 64 {
			blob[i] = seed ~ u8(i * 11 + round)
		}
		sb_reset(&g_sb)
		sb_push_bytes(&g_sb, blob[:])
		sb_op(&g_sb, OP_EQUALVERIFY)
		sb_op(&g_sb, OP_1)
		w4 := [1]StackElem{make_elem(blob[:])}
		res4 := exec_tapscript(g_sb.buf[:g_sb.len], w4[:], &tx)
		h = fnv1a64(h, u64(res4.err))
		h = fnv1a64(h, u64(res4.ops_executed))
		h = fnv1a64(h, res4.top_hash)
	}

	return h
}
