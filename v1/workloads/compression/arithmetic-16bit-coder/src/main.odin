package main

import "base:intrinsics"

g_src:     [CORPUS_SIZE]u8
g_dec:     [CORPUS_SIZE]u8
g_writer:  BitWriter
g_reader:  BitReader
g_model0:  FenwickModel
g_bank:    ContextBank
g_enc:     ArithEncoder
g_dec_st:  ArithDecoder

fnv64_u64 :: #force_inline proc "contextless" (h: u64, v: u64) -> u64 {
	return (h ~ v) * 1099511628211
}

fnv64_bytes :: proc "contextless" (h0: u64, data: []u8, n: u32) -> u64 {
	h := h0
	for i in 0 ..< n {
		h = (h ~ u64(data[i])) * 1099511628211
	}
	return h
}

run_order0 :: proc "contextless" (n: u32, h0: u64) -> (u64, u32) {
	fenwick_init(&g_model0)
	bit_writer_init(&g_writer)
	arith_enc_init(&g_enc)

	for i in 0 ..< n {
		sym := u32(g_src[i])
		arith_encode_symbol(&g_enc, &g_writer, &g_model0, sym)
		fenwick_increment(&g_model0, sym, 2)
	}
	arith_encode_symbol(&g_enc, &g_writer, &g_model0, EOF_SYM)
	comp_len := arith_enc_finish(&g_enc, &g_writer)

	enc_e1 := g_enc.e1_count
	enc_e2 := g_enc.e2_count
	enc_e3 := g_enc.e3_count
	enc_rescales := g_model0.rescales

	fenwick_init(&g_model0)
	bit_reader_init(&g_reader, comp_len)
	arith_dec_init(&g_dec_st, &g_reader, g_writer.buf[:])

	dec_len: u32 = 0
	for {
		sym := arith_decode_symbol(&g_dec_st, &g_reader, g_writer.buf[:], &g_model0)
		if sym == EOF_SYM {
			break
		}
		if dec_len >= n {
			intrinsics.trap()
		}
		g_dec[dec_len] = u8(sym)
		dec_len += 1
		fenwick_increment(&g_model0, sym, 2)
	}

	if dec_len != n {
		intrinsics.trap()
	}
	for i in 0 ..< n {
		if g_dec[i] != g_src[i] {
			intrinsics.trap()
		}
	}

	h := h0
	h = fnv64_u64(h, u64(comp_len))
	h = fnv64_u64(h, u64(enc_e1))
	h = fnv64_u64(h, u64(enc_e2))
	h = fnv64_u64(h, u64(enc_e3))
	h = fnv64_u64(h, u64(enc_rescales))
	h = fnv64_bytes(h, g_writer.buf[:], comp_len)
	h = fnv64_bytes(h, g_dec[:], dec_len)
	return h, comp_len
}

run_order1 :: proc "contextless" (n: u32, h0: u64) -> (u64, u32) {
	context_bank_init(&g_bank)
	bit_writer_init(&g_writer)
	arith_enc_init(&g_enc)

	prev: u8 = 0
	for i in 0 ..< n {
		ctx := context_index(prev)
		sym := u32(g_src[i])
		arith_encode_symbol(&g_enc, &g_writer, &g_bank.models[ctx], sym)
		fenwick_increment(&g_bank.models[ctx], sym, 4)
		prev = g_src[i]
	}
	end_ctx := context_index(prev)
	arith_encode_symbol(&g_enc, &g_writer, &g_bank.models[end_ctx], EOF_SYM)
	comp_len := arith_enc_finish(&g_enc, &g_writer)

	enc_e3 := g_enc.e3_count

	context_bank_init(&g_bank)
	bit_reader_init(&g_reader, comp_len)
	arith_dec_init(&g_dec_st, &g_reader, g_writer.buf[:])

	prev = 0
	dec_len: u32 = 0
	for {
		ctx := context_index(prev)
		sym := arith_decode_symbol(&g_dec_st, &g_reader, g_writer.buf[:], &g_bank.models[ctx])
		if sym == EOF_SYM {
			break
		}
		if dec_len >= n {
			intrinsics.trap()
		}
		b := u8(sym)
		g_dec[dec_len] = b
		dec_len += 1
		fenwick_increment(&g_bank.models[ctx], sym, 4)
		prev = b
	}

	if dec_len != n {
		intrinsics.trap()
	}
	for i in 0 ..< n {
		if g_dec[i] != g_src[i] {
			intrinsics.trap()
		}
	}

	h := h0
	h = fnv64_u64(h, u64(comp_len))
	h = fnv64_u64(h, u64(enc_e3))
	h = fnv64_bytes(h, g_writer.buf[:], comp_len)
	h = fnv64_bytes(h, g_dec[:], dec_len)
	return h, comp_len
}

@(export)
benchmark :: proc "c" () -> u64 {
	h: u64 = 14695981039346656037
	len0_a, len1_a, len0_b, len1_b, len0_c, len1_c: u32

	fill_structured_code(g_src[:], CORPUS_SIZE)
	h, len0_a = run_order0(CORPUS_SIZE, h)
	h, len1_a = run_order1(CORPUS_SIZE, h)
	if len1_a >= len0_a {
		intrinsics.trap()
	}

	fill_markov_quantized(g_src[:], CORPUS_SIZE)
	h, len0_b = run_order0(CORPUS_SIZE, h)
	h, len1_b = run_order1(CORPUS_SIZE, h)
	if len0_b >= CORPUS_SIZE || len1_b >= len0_b {
		intrinsics.trap()
	}

	fill_skewed_events(g_src[:], CORPUS_SIZE)
	h, len0_c = run_order0(CORPUS_SIZE, h)
	h, len1_c = run_order1(CORPUS_SIZE, h)
	if len0_c >= CORPUS_SIZE || len1_c >= CORPUS_SIZE {
		intrinsics.trap()
	}

	return h
}
