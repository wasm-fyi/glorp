package main

SHAKE128_RATE :: 168
SHAKE256_RATE :: 136
SHA3_256_RATE :: 136
SHA3_512_RATE :: 72

KeccakState :: struct {
	s:   [25]u64,
	pos: u32,
}

@(rodata)
KECCAKF_RC := [24]u64{
	0x0000000000000001, 0x0000000000008082,
	0x800000000000808a, 0x8000000080008000,
	0x000000000000808b, 0x0000000080000001,
	0x8000000080008081, 0x8000000000008009,
	0x000000000000008a, 0x0000000000000088,
	0x0000000080008009, 0x000000008000000a,
	0x000000008000808b, 0x800000000000008b,
	0x8000000000008089, 0x8000000000008003,
	0x8000000000008002, 0x8000000000000080,
	0x000000000000800a, 0x800000008000000a,
	0x8000000080008081, 0x8000000000008080,
	0x0000000080000001, 0x8000000080008008,
}

rol64 :: #force_inline proc "contextless" (x: u64, s: u32) -> u64 {
	return (x << s) | (x >> (64 - s))
}

keccak_f1600 :: proc "contextless" (st: ^[25]u64) {
	aba := st[0];  abe := st[1];  abi := st[2];  abo := st[3];  abu := st[4]
	aga := st[5];  age := st[6];  agi := st[7];  ago := st[8];  agu := st[9]
	aka := st[10]; ake := st[11]; aki := st[12]; ako := st[13]; aku := st[14]
	ama := st[15]; ame := st[16]; ami := st[17]; amo := st[18]; amu := st[19]
	asa := st[20]; ase := st[21]; asi := st[22]; aso := st[23]; asu := st[24]

	for round := 0; round < 24; round += 2 {
		bca := aba ~ aga ~ aka ~ ama ~ asa
		bce := abe ~ age ~ ake ~ ame ~ ase
		bci := abi ~ agi ~ aki ~ ami ~ asi
		bco := abo ~ ago ~ ako ~ amo ~ aso
		bcu := abu ~ agu ~ aku ~ amu ~ asu

		da := bcu ~ rol64(bce, 1)
		de := bca ~ rol64(bci, 1)
		di := bce ~ rol64(bco, 1)
		do_ := bci ~ rol64(bcu, 1)
		du := bco ~ rol64(bca, 1)

		aba ~= da; bca = aba
		age ~= de; bce = rol64(age, 44)
		aki ~= di; bci = rol64(aki, 43)
		amo ~= do_; bco = rol64(amo, 21)
		asu ~= du; bcu = rol64(asu, 14)
		eba := bca ~ ((~bce) & bci) ~ KECCAKF_RC[round]
		ebe := bce ~ ((~bci) & bco)
		ebi := bci ~ ((~bco) & bcu)
		ebo := bco ~ ((~bcu) & bca)
		ebu := bcu ~ ((~bca) & bce)

		abo ~= do_; bca = rol64(abo, 28)
		agu ~= du; bce = rol64(agu, 20)
		aka ~= da; bci = rol64(aka, 3)
		ame ~= de; bco = rol64(ame, 45)
		asi ~= di; bcu = rol64(asi, 61)
		ega := bca ~ ((~bce) & bci)
		ege := bce ~ ((~bci) & bco)
		egi := bci ~ ((~bco) & bcu)
		ego := bco ~ ((~bcu) & bca)
		egu := bcu ~ ((~bca) & bce)

		abe ~= de; bca = rol64(abe, 1)
		agi ~= di; bce = rol64(agi, 6)
		ako ~= do_; bci = rol64(ako, 25)
		amu ~= du; bco = rol64(amu, 8)
		asa ~= da; bcu = rol64(asa, 18)
		eka := bca ~ ((~bce) & bci)
		eke := bce ~ ((~bci) & bco)
		eki := bci ~ ((~bco) & bcu)
		eko := bco ~ ((~bcu) & bca)
		eku := bcu ~ ((~bca) & bce)

		abu ~= du; bca = rol64(abu, 27)
		aga ~= da; bce = rol64(aga, 36)
		ake ~= de; bci = rol64(ake, 10)
		ami ~= di; bco = rol64(ami, 15)
		aso ~= do_; bcu = rol64(aso, 56)
		ema := bca ~ ((~bce) & bci)
		eme := bce ~ ((~bci) & bco)
		emi := bci ~ ((~bco) & bcu)
		emo := bco ~ ((~bcu) & bca)
		emu := bcu ~ ((~bca) & bce)

		abi ~= di; bca = rol64(abi, 62)
		ago ~= do_; bce = rol64(ago, 55)
		aku ~= du; bci = rol64(aku, 39)
		ama ~= da; bco = rol64(ama, 41)
		ase ~= de; bcu = rol64(ase, 2)
		esa := bca ~ ((~bce) & bci)
		ese := bce ~ ((~bci) & bco)
		esi := bci ~ ((~bco) & bcu)
		eso := bco ~ ((~bcu) & bca)
		esu := bcu ~ ((~bca) & bce)

		// Round 2
		bca = eba ~ ega ~ eka ~ ema ~ esa
		bce = ebe ~ ege ~ eke ~ eme ~ ese
		bci = ebi ~ egi ~ eki ~ emi ~ esi
		bco = ebo ~ ego ~ eko ~ emo ~ eso
		bcu = ebu ~ egu ~ eku ~ emu ~ esu

		da = bcu ~ rol64(bce, 1)
		de = bca ~ rol64(bci, 1)
		di = bce ~ rol64(bco, 1)
		do_ = bci ~ rol64(bcu, 1)
		du = bco ~ rol64(bca, 1)

		eba ~= da; bca = eba
		ege ~= de; bce = rol64(ege, 44)
		eki ~= di; bci = rol64(eki, 43)
		emo ~= do_; bco = rol64(emo, 21)
		esu ~= du; bcu = rol64(esu, 14)
		aba = bca ~ ((~bce) & bci) ~ KECCAKF_RC[round + 1]
		abe = bce ~ ((~bci) & bco)
		abi = bci ~ ((~bco) & bcu)
		abo = bco ~ ((~bcu) & bca)
		abu = bcu ~ ((~bca) & bce)

		ebo ~= do_; bca = rol64(ebo, 28)
		egu ~= du; bce = rol64(egu, 20)
		eka ~= da; bci = rol64(eka, 3)
		eme ~= de; bco = rol64(eme, 45)
		esi ~= di; bcu = rol64(esi, 61)
		aga = bca ~ ((~bce) & bci)
		age = bce ~ ((~bci) & bco)
		agi = bci ~ ((~bco) & bcu)
		ago = bco ~ ((~bcu) & bca)
		agu = bcu ~ ((~bca) & bce)

		ebe ~= de; bca = rol64(ebe, 1)
		egi ~= di; bce = rol64(egi, 6)
		eko ~= do_; bci = rol64(eko, 25)
		emu ~= du; bco = rol64(emu, 8)
		esa ~= da; bcu = rol64(esa, 18)
		aka = bca ~ ((~bce) & bci)
		ake = bce ~ ((~bci) & bco)
		aki = bci ~ ((~bco) & bcu)
		ako = bco ~ ((~bcu) & bca)
		aku = bcu ~ ((~bca) & bce)

		ebu ~= du; bca = rol64(ebu, 27)
		ega ~= da; bce = rol64(ega, 36)
		eke ~= de; bci = rol64(eke, 10)
		emi ~= di; bco = rol64(emi, 15)
		eso ~= do_; bcu = rol64(eso, 56)
		ama = bca ~ ((~bce) & bci)
		ame = bce ~ ((~bci) & bco)
		ami = bci ~ ((~bco) & bcu)
		amo = bco ~ ((~bcu) & bca)
		amu = bcu ~ ((~bca) & bce)

		ebi ~= di; bca = rol64(ebi, 62)
		ego ~= do_; bce = rol64(ego, 55)
		eku ~= du; bci = rol64(eku, 39)
		ema ~= da; bco = rol64(ema, 41)
		ese ~= de; bcu = rol64(ese, 2)
		asa = bca ~ ((~bce) & bci)
		ase = bce ~ ((~bci) & bco)
		asi = bci ~ ((~bco) & bcu)
		aso = bco ~ ((~bcu) & bca)
		asu = bcu ~ ((~bca) & bce)
	}

	st[0] = aba;  st[1] = abe;  st[2] = abi;  st[3] = abo;  st[4] = abu
	st[5] = aga;  st[6] = age;  st[7] = agi;  st[8] = ago;  st[9] = agu
	st[10] = aka; st[11] = ake; st[12] = aki; st[13] = ako; st[14] = aku
	st[15] = ama; st[16] = ame; st[17] = ami; st[18] = amo; st[19] = amu
	st[20] = asa; st[21] = ase; st[22] = asi; st[23] = aso; st[24] = asu
}

keccak_init :: proc "contextless" (st: ^KeccakState) {
	for i := 0; i < 25; i += 1 {
		st.s[i] = 0
	}
	st.pos = 0
}

keccak_absorb :: proc "contextless" (st: ^KeccakState, rate: u32, input: []u8) {
	pos := st.pos
	for idx := 0; idx < len(input); idx += 1 {
		st.s[pos >> 3] ~= u64(input[idx]) << (8 * (pos & 7))
		pos += 1
		if pos == rate {
			keccak_f1600(&st.s)
			pos = 0
		}
	}
	st.pos = pos
}

keccak_finalize :: proc "contextless" (st: ^KeccakState, rate: u32, pad: u8) {
	pos := st.pos
	st.s[pos >> 3] ~= u64(pad) << (8 * (pos & 7))
	st.s[(rate - 1) >> 3] ~= u64(0x80) << (8 * ((rate - 1) & 7))
	st.pos = rate
}

keccak_squeeze :: proc "contextless" (st: ^KeccakState, rate: u32, out: []u8) {
	pos := st.pos
	for idx := 0; idx < len(out); idx += 1 {
		if pos == rate {
			keccak_f1600(&st.s)
			pos = 0
		}
		w := st.s[pos >> 3]
		out[idx] = u8(w >> (8 * (pos & 7)))
		pos += 1
	}
	st.pos = pos
}

keccak_squeezeblocks :: proc "contextless" (st: ^KeccakState, rate: u32, out: []u8, nblocks: u32) {
	nwords := rate >> 3
	for b: u32 = 0; b < nblocks; b += 1 {
		keccak_f1600(&st.s)
		base := b * rate
		for i: u32 = 0; i < nwords; i += 1 {
			w := st.s[i]
			off := base + i * 8
			for k: u32 = 0; k < 8; k += 1 {
				out[off + k] = u8(w >> (8 * k))
			}
		}
	}
}

sha3_256 :: proc "contextless" (out: []u8, input: []u8) {
	st: KeccakState
	keccak_init(&st)
	keccak_absorb(&st, SHA3_256_RATE, input)
	keccak_finalize(&st, SHA3_256_RATE, 0x06)
	keccak_squeeze(&st, SHA3_256_RATE, out[:32])
}

sha3_512 :: proc "contextless" (out: []u8, input: []u8) {
	st: KeccakState
	keccak_init(&st)
	keccak_absorb(&st, SHA3_512_RATE, input)
	keccak_finalize(&st, SHA3_512_RATE, 0x06)
	keccak_squeeze(&st, SHA3_512_RATE, out[:64])
}

shake256 :: proc "contextless" (out: []u8, input: []u8) {
	st: KeccakState
	keccak_init(&st)
	keccak_absorb(&st, SHAKE256_RATE, input)
	keccak_finalize(&st, SHAKE256_RATE, 0x1F)
	keccak_squeeze(&st, SHAKE256_RATE, out)
}

shake256_prf :: proc "contextless" (out: []u8, seed: []u8, nonce: u8) {
	buf: [33]u8
	for i := 0; i < 32; i += 1 {
		buf[i] = seed[i]
	}
	buf[32] = nonce
	shake256(out, buf[:])
}

xof_absorb :: proc "contextless" (st: ^KeccakState, seed: []u8, x: u8, y: u8) {
	ext: [34]u8
	for i := 0; i < 32; i += 1 {
		ext[i] = seed[i]
	}
	ext[32] = x
	ext[33] = y
	keccak_init(st)
	keccak_absorb(st, SHAKE128_RATE, ext[:])
	keccak_finalize(st, SHAKE128_RATE, 0x1F)
}

xof_squeezeblocks :: proc "contextless" (st: ^KeccakState, out: []u8, nblocks: u32) {
	keccak_squeezeblocks(st, SHAKE128_RATE, out, nblocks)
}
