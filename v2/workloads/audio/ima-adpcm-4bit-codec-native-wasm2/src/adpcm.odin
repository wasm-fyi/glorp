package main

// Standard IMA/DVI 4-bit ADPCM step-size lookup table (89 entries).
IMA_STEP_TABLE := [89]i32{
	7, 8, 9, 10, 11, 12, 13, 14, 16, 17,
	19, 21, 23, 25, 28, 31, 34, 37, 41, 45,
	50, 55, 60, 66, 73, 80, 88, 97, 107, 118,
	130, 143, 157, 173, 190, 209, 230, 253, 279, 307,
	337, 371, 408, 449, 494, 544, 598, 658, 724, 796,
	876, 963, 1060, 1166, 1282, 1411, 1552, 1707, 1878, 2066,
	2272, 2499, 2749, 3024, 3327, 3660, 4026, 4428, 4871, 5358,
	5894, 6484, 7132, 7845, 8630, 9493, 10442, 11487, 12635, 13899,
	15289, 16818, 18500, 20350, 22385, 24623, 27086, 29794, 32767,
}

// 4-bit nibble step-index adjustment table (16 entries).
IMA_INDEX_TABLE := [16]i32{
	-1, -1, -1, -1, 2, 4, 6, 8,
	-1, -1, -1, -1, 2, 4, 6, 8,
}

ImaState :: struct {
	predictor:  i32,
	step_index: i32,
}

clamp_i16 :: proc "contextless" (v: i32) -> i32 {
	if v > 32767 do return 32767
	if v < -32768 do return -32768
	return v
}

clamp_index :: proc "contextless" (idx: i32) -> i32 {
	if idx < 0 do return 0
	if idx > 88 do return 88
	return idx
}

ima_encode_sample :: proc "contextless" (state: ^ImaState, sample: i16) -> u8 {
	step := IMA_STEP_TABLE[state.step_index]
	diff := i32(sample) - state.predictor

	nibble: u8 = 0
	if diff < 0 {
		nibble = 8
		diff = -diff
	}

	delta := step >> 3
	if diff >= step {
		nibble |= 4
		diff -= step
		delta += step
	}
	step >>= 1
	if diff >= step {
		nibble |= 2
		diff -= step
		delta += step
	}
	step >>= 1
	if diff >= step {
		nibble |= 1
		delta += step
	}

	if (nibble & 8) != 0 {
		state.predictor -= delta
	} else {
		state.predictor += delta
	}
	state.predictor = clamp_i16(state.predictor)
	state.step_index = clamp_index(state.step_index + IMA_INDEX_TABLE[nibble])
	return nibble
}

ima_decode_nibble :: proc "contextless" (state: ^ImaState, nibble: u8) -> i16 {
	step := IMA_STEP_TABLE[state.step_index]
	delta := step >> 3
	if (nibble & 4) != 0 do delta += step
	if (nibble & 2) != 0 do delta += step >> 1
	if (nibble & 1) != 0 do delta += step >> 2

	if (nibble & 8) != 0 {
		state.predictor -= delta
	} else {
		state.predictor += delta
	}
	state.predictor = clamp_i16(state.predictor)
	state.step_index = clamp_index(state.step_index + IMA_INDEX_TABLE[nibble & 0x0F])
	return i16(state.predictor)
}

// Encodes an even-length PCM block into IMA ADPCM:
// 4-byte Microsoft/DVI block header (le i16 initial predictor, u8 step_index, u8 0)
// followed by packed low-nibble-first 4-bit ADPCM stream.
ima_encode_block :: proc "contextless" (pcm: []i16, out_bytes: []u8, init_index: i32) -> int {
	if len(pcm) == 0 do return 0
	p0 := pcm[0]
	out_bytes[0] = u8(u16(p0) & 0xFF)
	out_bytes[1] = u8((u16(p0) >> 8) & 0xFF)
	idx := clamp_index(init_index)
	out_bytes[2] = u8(idx)
	out_bytes[3] = 0

	state := ImaState{
		predictor  = i32(p0),
		step_index = idx,
	}

	pos := 4
	i := 1
	for i + 1 < len(pcm) {
		lo := ima_encode_sample(&state, pcm[i])
		hi := ima_encode_sample(&state, pcm[i + 1])
		out_bytes[pos] = (lo & 0x0F) | ((hi & 0x0F) << 4)
		pos += 1
		i += 2
	}
	if i < len(pcm) {
		lo := ima_encode_sample(&state, pcm[i])
		out_bytes[pos] = lo & 0x0F
		pos += 1
	}
	return pos
}

ima_decode_block :: proc "contextless" (in_bytes: []u8, pcm_out: []i16, num_samples: int) -> int {
	if num_samples <= 0 || len(in_bytes) < 4 do return 0
	p0_u := u16(in_bytes[0]) | (u16(in_bytes[1]) << 8)
	p0 := i16(p0_u)
	idx := clamp_index(i32(in_bytes[2]))

	pcm_out[0] = p0
	state := ImaState{
		predictor  = i32(p0),
		step_index = idx,
	}

	out_i := 1
	in_i := 4
	for out_i < num_samples && in_i < len(in_bytes) {
		b := in_bytes[in_i]
		in_i += 1
		pcm_out[out_i] = ima_decode_nibble(&state, b & 0x0F)
		out_i += 1
		if out_i < num_samples {
			pcm_out[out_i] = ima_decode_nibble(&state, (b >> 4) & 0x0F)
			out_i += 1
		}
	}
	return out_i
}
