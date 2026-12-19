package main

ScriptBuilder :: struct {
	buf: [512]u8,
	len: int,
}

sb_reset :: proc "contextless" (sb: ^ScriptBuilder) {
	sb.len = 0
}

sb_op :: proc "contextless" (sb: ^ScriptBuilder, op: u8) {
	sb.buf[sb.len] = op
	sb.len += 1
}

sb_push_bytes :: proc "contextless" (sb: ^ScriptBuilder, data: []u8) {
	n := len(data)
	if n == 0 {
		sb_op(sb, OP_0)
		return
	}
	if n == 1 && data[0] >= 1 && data[0] <= 16 {
		sb_op(sb, OP_1 + data[0] - 1)
		return
	}
	if n == 1 && data[0] == 0x81 {
		sb_op(sb, OP_1NEGATE)
		return
	}
	if n <= 75 {
		sb_op(sb, u8(n))
	} else {
		sb_op(sb, OP_PUSHDATA1)
		sb_op(sb, u8(n))
	}
	for i in 0 ..< n {
		sb.buf[sb.len] = data[i]
		sb.len += 1
	}
}

sb_push_num :: proc "contextless" (sb: ^ScriptBuilder, v: i64) {
	if v == -1 {
		sb_op(sb, OP_1NEGATE)
		return
	}
	if v == 0 {
		sb_op(sb, OP_0)
		return
	}
	if v >= 1 && v <= 16 {
		sb_op(sb, OP_1 + u8(v) - 1)
		return
	}
	tmp: [16]u8
	n := encode_scriptnum(v, tmp[:])
	sb_push_bytes(sb, tmp[:n])
}

make_pubkey :: proc "contextless" (seed: u8, out: ^[32]u8) {
	for i in 0 ..< 32 {
		out[i] = seed ~ u8((i * 31 + 11) & 0xff)
	}
}

make_tx :: proc "contextless" (locktime: u32, seq: u32, seed: u8) -> TxContext {
	tx: TxContext
	tx.tx_locktime = locktime
	tx.tx_sequence = seq
	for i in 0 ..< 32 {
		tx.tx_sighash[i] = seed ~ u8((i * 13 + 3) & 0xff)
	}
	return tx
}

make_elem :: proc "contextless" (data: []u8) -> StackElem {
	e: StackElem
	e.len = u16(len(data))
	for i in 0 ..< len(data) {
		e.data[i] = data[i]
	}
	return e
}

// 1. Lightning-style HTLC Tapscript:
// OP_IF <hashlock> OP_SHA256 <expected_digest> OP_EQUALVERIFY <pk_receiver> OP_CHECKSIG
// OP_ELSE <csv_delay> OP_CHECKSEQUENCEVERIFY OP_DROP <pk_sender> OP_CHECKSIG OP_ENDIF
build_htlc_script :: proc "contextless" (sb: ^ScriptBuilder, digest: []u8, pk_recv: []u8, csv_delay: i64, pk_send: []u8) {
	sb_reset(sb)
	sb_op(sb, OP_IF)
	sb_op(sb, OP_SHA256)
	sb_push_bytes(sb, digest)
	sb_op(sb, OP_EQUALVERIFY)
	sb_push_bytes(sb, pk_recv)
	sb_op(sb, OP_CHECKSIG)
	sb_op(sb, OP_ELSE)
	sb_push_num(sb, csv_delay)
	sb_op(sb, OP_CHECKSEQUENCEVERIFY)
	sb_op(sb, OP_DROP)
	sb_push_bytes(sb, pk_send)
	sb_op(sb, OP_CHECKSIG)
	sb_op(sb, OP_ENDIF)
}

// 2. Tapscript 2-of-3 multisig via OP_CHECKSIGADD + CLTV gate
build_tapscript_2of3 :: proc "contextless" (sb: ^ScriptBuilder, pk1, pk2, pk3: []u8, cltv_height: i64) {
	sb_reset(sb)
	sb_push_num(sb, cltv_height)
	sb_op(sb, OP_CHECKLOCKTIMEVERIFY)
	sb_op(sb, OP_DROP)
	sb_push_bytes(sb, pk1)
	sb_op(sb, OP_CHECKSIG)
	sb_push_bytes(sb, pk2)
	sb_op(sb, OP_CHECKSIGADD)
	sb_push_bytes(sb, pk3)
	sb_op(sb, OP_CHECKSIGADD)
	sb_push_num(sb, 2)
	sb_op(sb, OP_NUMEQUAL)
}

// 3. Altstack & ScriptNum math verification script
build_math_altstack_script :: proc "contextless" (sb: ^ScriptBuilder) {
	sb_reset(sb)
	// Witness: [a, b, c]
	sb_op(sb, OP_TOALTSTACK)      // [a, b] | alt: [c]
	sb_op(sb, OP_2DUP)            // [a, b, a, b]
	sb_op(sb, OP_ADD)             // [a, b, a+b]
	sb_op(sb, OP_ROT)             // [b, a+b, a]
	sb_op(sb, OP_ROT)             // [a+b, a, b]
	sb_op(sb, OP_SUB)             // [a+b, a-b]
	sb_op(sb, OP_ABS)             // [a+b, |a-b|]
	sb_op(sb, OP_MAX)             // [max(a+b, |a-b|)]
	sb_op(sb, OP_FROMALTSTACK)    // [m, c]
	sb_op(sb, OP_1ADD)            // [m, c+1]
	sb_op(sb, OP_TUCK)            // [c+1, m, c+1]
	sb_op(sb, OP_DROP)            // [c+1, m]
	sb_op(sb, OP_WITHIN)          // check (c+1) within [m, ...] wait: push hi first
	// Rewrite cleanly: push 0, 1000, OP_WITHIN -> check result in [0, 1000)
	sb_op(sb, OP_DROP)
	sb_push_num(sb, 0)
	sb_push_num(sb, 1000)
	sb_op(sb, OP_WITHIN)
}
