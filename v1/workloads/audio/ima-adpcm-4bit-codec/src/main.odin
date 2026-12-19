package main

BLOCK_SAMPLES :: 505
BLOCK_BYTES   :: 256
NUM_BLOCKS    :: 32

g_pcm_in:  [BLOCK_SAMPLES]i16
g_adpcm:   [BLOCK_BYTES]u8
g_pcm_out: [BLOCK_SAMPLES]i16
g_re_enc:  [BLOCK_BYTES]u8

// Deterministic 16-bit integer sine approximation via Bhaskara/parabolic wave
// plus harmonic shaping, avoiding any float host imports.
synth_sample :: proc "contextless" (phase: i32) -> i16 {
	// phase in [0, 65536)
	p := phase & 0xFFFF
	half := p & 0x7FFF
	// Parabolic sine approximation: 4 * x * (32768 - x) / 32768
	val := (i64(half) * i64(32768 - half)) >> 13
	if val > 32767 do val = 32767
	if (p & 0x8000) != 0 do val = -val
	return i16(val)
}

fnv1a64_bytes :: proc "contextless" (h: u64, data: []u8) -> u64 {
	acc := h
	for b in data {
		acc ~= u64(b)
		acc *= 0x100000001b3
	}
	return acc
}

fnv1a64_i16 :: proc "contextless" (h: u64, data: []i16) -> u64 {
	acc := h
	for s in data {
		u := u16(s)
		acc ~= u64(u & 0xFF)
		acc *= 0x100000001b3
		acc ~= u64((u >> 8) & 0xFF)
		acc *= 0x100000001b3
	}
	return acc
}

verify_ima_vectors :: proc "contextless" () -> bool {
	// 1. Constant zero input should produce zero nibbles and remain 0
	enc := ImaState{predictor = 0, step_index = 0}
	dec := ImaState{predictor = 0, step_index = 0}
	for _ in 0..<16 {
		nib := ima_encode_sample(&enc, 0)
		if nib != 0 do return false
		out := ima_decode_nibble(&dec, nib)
		if out != 0 do return false
	}

	// 2. Single positive impulse step check with step_index=0 (step=7):
	// diff=100 >= 7 -> bit4; rem=93 >= 3 -> bit2; rem=90 >= 1 -> bit1 => nibble=7
	// delta = (7>>3) + 7 + 3 + 1 = 11, new_index = 0 + 8 = 8
	enc2 := ImaState{predictor = 0, step_index = 0}
	dec2 := ImaState{predictor = 0, step_index = 0}
	n0 := ima_encode_sample(&enc2, 100)
	if n0 != 7 || enc2.predictor != 11 || enc2.step_index != 8 do return false
	d0 := ima_decode_nibble(&dec2, n0)
	if d0 != 11 || dec2.step_index != 8 do return false

	return true
}

@(export)
benchmark :: proc "c" () -> u64 {
	if !verify_ima_vectors() do return 0xDEAD000100000001

	checksum: u64 = 0xcbf29ce484222325
	rng: u64 = 0x494d415f41445043

	for blk in 0..<NUM_BLOCKS {
		mode := blk & 3
		freq_step := i32(420 + blk * 37)

		for i in 0..<BLOCK_SAMPLES {
			rng = rng * 6364136223846793005 + 1442695040888963407
			noise := i32(i16(rng >> 48)) >> 6

			s: i32 = 0
			switch mode {
			case 0:
				// Voiced speech-like formant blend
				f1 := i32(synth_sample(i32(i) * freq_step))
				f2 := i32(synth_sample(i32(i) * freq_step * 2)) >> 1
				f3 := i32(synth_sample(i32(i) * freq_step * 3)) >> 2
				s = ((f1 + f2 + f3) * 3) >> 3
			case 1:
				// Game SFX swept chirp with exponential-like decay envelope
				env := i32(BLOCK_SAMPLES - i)
				sweep := i32(i) * (freq_step + i32(i) * 4)
				s = (i32(synth_sample(sweep)) * env) / BLOCK_SAMPLES
			case 2:
				// Percussive transient + filtered noise burst
				decay := i32(32) >> u32(i / 48)
				s = ((i32(synth_sample(i32(i) * 1800)) * decay) >> 5) + noise
			case:
				// Polyphonic chiptune arpeggio
				a := i32(synth_sample(i32(i) * freq_step))
				b := i32(synth_sample(i32(i) * ((freq_step * 5) >> 2)))
				s = (a + b) >> 2
			}
			g_pcm_in[i] = i16(clamp_i16(s))
		}

		enc_bytes := ima_encode_block(g_pcm_in[:], g_adpcm[:], i32(blk * 3) & 31)
		if enc_bytes != BLOCK_BYTES do return 0xDEAD000100000002

		dec_count := ima_decode_block(g_adpcm[:enc_bytes], g_pcm_out[:], BLOCK_SAMPLES)
		if dec_count != BLOCK_SAMPLES do return 0xDEAD000100000003

		// Re-encode decoded output and verify energy/error bounds
		re_bytes := ima_encode_block(g_pcm_out[:], g_re_enc[:], i32(blk * 3) & 31)
		if re_bytes != BLOCK_BYTES do return 0xDEAD000100000004

		sig_energy: u64 = 0
		err_energy: u64 = 0
		for i in 0..<BLOCK_SAMPLES {
			orig := i64(g_pcm_in[i])
			rec := i64(g_pcm_out[i])
			d := orig - rec
			sig_energy += u64(orig * orig)
			err_energy += u64(d * d)
		}
		// Ensure codec achieves reasonable SNR (> 10:1 energy ratio on tonal audio)
		if mode != 2 && sig_energy < err_energy * 10 do return 0xDEAD000100000005

		checksum = fnv1a64_bytes(checksum, g_adpcm[:enc_bytes])
		checksum = fnv1a64_i16(checksum, g_pcm_out[:dec_count])
		checksum = fnv1a64_bytes(checksum, g_re_enc[:re_bytes])
		checksum ~= sig_energy ~ err_energy
		checksum *= 0x100000001b3
	}

	return checksum
}
