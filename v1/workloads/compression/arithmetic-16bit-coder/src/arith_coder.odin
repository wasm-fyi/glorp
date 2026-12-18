package main

ARITH_TOP :: 0xFFFF
ARITH_HALF :: 0x8000
ARITH_FIRST_QTR :: 0x4000
ARITH_THIRD_QTR :: 0xC000

NUM_CONTEXTS :: 16

ArithEncoder :: struct {
	low:            u32,
	high:           u32,
	underflow_bits: u32,
	e1_count:       u32,
	e2_count:       u32,
	e3_count:       u32,
}

ArithDecoder :: struct {
	low:   u32,
	high:  u32,
	value: u32,
}

arith_enc_init :: proc "contextless" (e: ^ArithEncoder) {
	e.low = 0
	e.high = ARITH_TOP
	e.underflow_bits = 0
	e.e1_count = 0
	e.e2_count = 0
	e.e3_count = 0
}

emit_bit_plus_follow :: #force_inline proc "contextless" (e: ^ArithEncoder, w: ^BitWriter, bit: u32) {
	bit_writer_put(w, bit)
	inv := bit ~ 1
	for e.underflow_bits > 0 {
		bit_writer_put(w, inv)
		e.underflow_bits -= 1
	}
}

arith_encode_symbol :: proc "contextless" (e: ^ArithEncoder, w: ^BitWriter, m: ^FenwickModel, sym: u32) {
	cum_lo, cum_hi := fenwick_get_range(m, sym)
	total := m.total
	rng := (e.high - e.low) + 1

	e.high = e.low + (rng * cum_hi) / total - 1
	e.low = e.low + (rng * cum_lo) / total

	for {
		if e.high < ARITH_HALF {
			e.e1_count += 1
			emit_bit_plus_follow(e, w, 0)
		} else if e.low >= ARITH_HALF {
			e.e2_count += 1
			emit_bit_plus_follow(e, w, 1)
			e.low -= ARITH_HALF
			e.high -= ARITH_HALF
		} else if e.low >= ARITH_FIRST_QTR && e.high < ARITH_THIRD_QTR {
			e.e3_count += 1
			e.underflow_bits += 1
			e.low -= ARITH_FIRST_QTR
			e.high -= ARITH_FIRST_QTR
		} else {
			break
		}
		e.low <<= 1
		e.high = (e.high << 1) | 1
	}
}

arith_enc_finish :: proc "contextless" (e: ^ArithEncoder, w: ^BitWriter) -> u32 {
	e.underflow_bits += 1
	if e.low < ARITH_FIRST_QTR {
		emit_bit_plus_follow(e, w, 0)
	} else {
		emit_bit_plus_follow(e, w, 1)
	}
	return bit_writer_flush(w)
}

arith_dec_init :: proc "contextless" (d: ^ArithDecoder, r: ^BitReader, buf: []u8) {
	d.low = 0
	d.high = ARITH_TOP
	d.value = 0
	for _ in 0 ..< 16 {
		d.value = (d.value << 1) | bit_reader_get(r, buf)
	}
}

arith_decode_symbol :: proc "contextless" (d: ^ArithDecoder, r: ^BitReader, buf: []u8, m: ^FenwickModel) -> u32 {
	rng := (d.high - d.low) + 1
	total := m.total
	target := (((d.value - d.low + 1) * total) - 1) / rng

	sym, cum_lo, cum_hi := fenwick_find_symbol(m, target)

	d.high = d.low + (rng * cum_hi) / total - 1
	d.low = d.low + (rng * cum_lo) / total

	for {
		if d.high < ARITH_HALF {
			// lower half
		} else if d.low >= ARITH_HALF {
			d.value -= ARITH_HALF
			d.low -= ARITH_HALF
			d.high -= ARITH_HALF
		} else if d.low >= ARITH_FIRST_QTR && d.high < ARITH_THIRD_QTR {
			d.value -= ARITH_FIRST_QTR
			d.low -= ARITH_FIRST_QTR
			d.high -= ARITH_FIRST_QTR
		} else {
			break
		}
		d.low <<= 1
		d.high = (d.high << 1) | 1
		d.value = (d.value << 1) | bit_reader_get(r, buf)
	}

	return sym
}

ContextBank :: struct {
	models: [NUM_CONTEXTS]FenwickModel,
}

context_bank_init :: proc "contextless" (bank: ^ContextBank) {
	for i in 0 ..< NUM_CONTEXTS {
		fenwick_init(&bank.models[i])
	}
}

context_index :: #force_inline proc "contextless" (prev: u8) -> u32 {
	// High nibble + parity bit folds ASCII/binary context cleanly into 16 Fenwick trees
	return u32((prev >> 4) ~ ((prev & 1) << 2)) & (NUM_CONTEXTS - 1)
}
