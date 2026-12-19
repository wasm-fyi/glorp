package main

MuxWriter :: struct {
	buf: ^[16384]u8,
	len: int,
}

mw_byte :: proc "contextless" (w: ^MuxWriter, b: u8) {
	w.buf[w.len] = b
	w.len += 1
}

mw_bytes :: proc "contextless" (w: ^MuxWriter, data: []u8) {
	for i := 0; i < len(data); i += 1 {
		mw_byte(w, data[i])
	}
}

mw_id :: proc "contextless" (w: ^MuxWriter, id: u64) {
	if id <= 0xFF {
		mw_byte(w, u8(id))
	} else if id <= 0xFFFF {
		mw_byte(w, u8(id >> 8))
		mw_byte(w, u8(id))
	} else if id <= 0xFFFFFF {
		mw_byte(w, u8(id >> 16))
		mw_byte(w, u8(id >> 8))
		mw_byte(w, u8(id))
	} else {
		mw_byte(w, u8(id >> 24))
		mw_byte(w, u8(id >> 16))
		mw_byte(w, u8(id >> 8))
		mw_byte(w, u8(id))
	}
}

mw_vint_size_u64 :: proc "contextless" (w: ^MuxWriter, val: u64) {
	if val < 0x7F {
		mw_byte(w, u8(0x80 | val))
	} else if val < 0x3FFF {
		mw_byte(w, u8(0x40 | (val >> 8)))
		mw_byte(w, u8(val))
	} else {
		mw_byte(w, u8(0x20 | (val >> 16)))
		mw_byte(w, u8(val >> 8))
		mw_byte(w, u8(val))
	}
}

mw_unknown_size_8 :: proc "contextless" (w: ^MuxWriter) {
	mw_byte(w, 0x01)
	for i := 0; i < 7; i += 1 do mw_byte(w, 0xFF)
}

mw_elem_uint :: proc "contextless" (w: ^MuxWriter, id: u64, val: u64) {
	mw_id(w, id)
	if val <= 0xFF {
		mw_vint_size_u64(w, 1)
		mw_byte(w, u8(val))
	} else if val <= 0xFFFF {
		mw_vint_size_u64(w, 2)
		mw_byte(w, u8(val >> 8))
		mw_byte(w, u8(val))
	} else if val <= 0xFFFFFF {
		mw_vint_size_u64(w, 3)
		mw_byte(w, u8(val >> 16))
		mw_byte(w, u8(val >> 8))
		mw_byte(w, u8(val))
	} else {
		mw_vint_size_u64(w, 4)
		mw_byte(w, u8(val >> 24))
		mw_byte(w, u8(val >> 16))
		mw_byte(w, u8(val >> 8))
		mw_byte(w, u8(val))
	}
}

mw_elem_str :: proc "contextless" (w: ^MuxWriter, id: u64, s: string) {
	mw_id(w, id)
	mw_vint_size_u64(w, u64(len(s)))
	for i := 0; i < len(s); i += 1 {
		mw_byte(w, s[i])
	}
}

mw_elem_f64 :: proc "contextless" (w: ^MuxWriter, id: u64, f: f64) {
	mw_id(w, id)
	mw_vint_size_u64(w, 8)
	bits := transmute(u64)f
	for s := 56; s >= 0; s -= 8 {
		mw_byte(w, u8(bits >> u32(s)))
	}
}

mw_begin_master_2b :: proc "contextless" (w: ^MuxWriter, id: u64) -> int {
	mw_id(w, id)
	pos := w.len
	mw_byte(w, 0x40)
	mw_byte(w, 0x00)
	return pos
}

mw_end_master_2b :: proc "contextless" (w: ^MuxWriter, size_pos: int) {
	sz := w.len - (size_pos + 2)
	w.buf[size_pos] = u8(0x40 | ((sz >> 8) & 0x3F))
	w.buf[size_pos + 1] = u8(sz & 0xFF)
}

mw_write_signed_vint_2b :: proc "contextless" (w: ^MuxWriter, delta: i64) {
	biased := u64(delta + VINT_SINT_BIAS[2])
	w.buf[w.len] = u8(0x40 | ((biased >> 8) & 0x3F))
	w.buf[w.len + 1] = u8(biased & 0xFF)
	w.len += 2
}

fill_synth_frame :: proc "contextless" (dst: []u8, seed: u32) {
	s := seed
	for i := 0; i < len(dst); i += 1 {
		s = s * 1664525 + 1013904223
		dst[i] = u8((s >> 16) ~ u32(i * 13))
	}
}

mw_write_block_hdr :: proc "contextless" (w: ^MuxWriter, track_num: u64, rel_tc: i16, flags: u8) {
	mw_vint_size_u64(w, track_num)
	u := u16(rel_tc)
	mw_byte(w, u8(u >> 8))
	mw_byte(w, u8(u))
	mw_byte(w, flags)
}

mw_write_simple_block_single :: proc "contextless" (w: ^MuxWriter, track_num: u64, rel_tc: i16, keyframe: bool, payload: []u8) {
	mw_id(w, ID_SIMPLE_BLOCK)
	sz_pos := mw_begin_master_2b_raw(w)
	flags: u8 = keyframe ? 0x80 : 0x00
	mw_write_block_hdr(w, track_num, rel_tc, flags)
	mw_bytes(w, payload)
	mw_end_master_2b(w, sz_pos)
}

mw_begin_master_2b_raw :: proc "contextless" (w: ^MuxWriter) -> int {
	pos := w.len
	mw_byte(w, 0x40)
	mw_byte(w, 0x00)
	return pos
}

mw_write_simple_block_xiph :: proc "contextless" (w: ^MuxWriter, track_num: u64, rel_tc: i16, f0: []u8, f1: []u8, f2: []u8) {
	mw_id(w, ID_SIMPLE_BLOCK)
	sz_pos := mw_begin_master_2b_raw(w)
	mw_write_block_hdr(w, track_num, rel_tc, 0x02) // lacing = 01 (Xiph)
	mw_byte(w, 2) // 3 frames (count - 1)
	// Xiph sizes for f0 and f1
	for sz in ([2]int{len(f0), len(f1)}) {
		rem := sz
		for rem >= 255 {
			mw_byte(w, 255)
			rem -= 255
		}
		mw_byte(w, u8(rem))
	}
	mw_bytes(w, f0)
	mw_bytes(w, f1)
	mw_bytes(w, f2)
	mw_end_master_2b(w, sz_pos)
}

mw_write_simple_block_fixed :: proc "contextless" (w: ^MuxWriter, track_num: u64, rel_tc: i16, f0: []u8, f1: []u8, f2: []u8, f3: []u8) {
	mw_id(w, ID_SIMPLE_BLOCK)
	sz_pos := mw_begin_master_2b_raw(w)
	mw_write_block_hdr(w, track_num, rel_tc, 0x04) // lacing = 10 (Fixed)
	mw_byte(w, 3) // 4 frames
	mw_bytes(w, f0)
	mw_bytes(w, f1)
	mw_bytes(w, f2)
	mw_bytes(w, f3)
	mw_end_master_2b(w, sz_pos)
}

mw_write_simple_block_ebml :: proc "contextless" (w: ^MuxWriter, track_num: u64, rel_tc: i16, keyframe: bool, f0: []u8, f1: []u8, f2: []u8) {
	mw_id(w, ID_SIMPLE_BLOCK)
	sz_pos := mw_begin_master_2b_raw(w)
	flags: u8 = (keyframe ? 0x80 : 0x00) | 0x06 // lacing = 11 (EBML)
	mw_write_block_hdr(w, track_num, rel_tc, flags)
	mw_byte(w, 2) // 3 frames
	mw_vint_size_u64(w, u64(len(f0)))
	mw_write_signed_vint_2b(w, i64(len(f1)) - i64(len(f0)))
	mw_bytes(w, f0)
	mw_bytes(w, f1)
	mw_bytes(w, f2)
	mw_end_master_2b(w, sz_pos)
}

build_container_stream :: proc "contextless" (out_buf: ^[16384]u8, doc_type: string, unknown_seg: bool) -> int {
	w := MuxWriter{buf = out_buf, len = 0}
	scratch: [512]u8
	s0: [120]u8
	s1: [270]u8
	s2: [90]u8
	s3: [64]u8

	// 1. EBML Header
	ebml_p := mw_begin_master_2b(&w, ID_EBML)
	mw_elem_uint(&w, ID_EBML_VERSION, 1)
	mw_elem_uint(&w, ID_EBML_READ_VERSION, 1)
	mw_elem_uint(&w, ID_EBML_MAX_ID_LEN, 4)
	mw_elem_uint(&w, ID_EBML_MAX_SIZE_LEN, 8)
	mw_elem_str(&w, ID_DOC_TYPE, doc_type)
	mw_elem_uint(&w, ID_DOC_TYPE_VERSION, 4)
	mw_end_master_2b(&w, ebml_p)

	// 2. Segment (either unknown-size streaming WebM or sized Matroska)
	seg_p := -1
	if unknown_seg {
		mw_id(&w, ID_SEGMENT)
		mw_unknown_size_8(&w)
	} else {
		seg_p = mw_begin_master_2b(&w, ID_SEGMENT)
	}

	// SeekHead
	sh_p := mw_begin_master_2b(&w, ID_SEEK_HEAD)
	sk_p := mw_begin_master_2b(&w, ID_SEEK)
	mw_elem_uint(&w, ID_SEEK_ID, ID_INFO)
	mw_elem_uint(&w, ID_SEEK_POSITION, 64)
	mw_end_master_2b(&w, sk_p)
	mw_end_master_2b(&w, sh_p)

	// Info
	info_p := mw_begin_master_2b(&w, ID_INFO)
	mw_elem_uint(&w, ID_TIMECODE_SCALE, 1000000)
	mw_elem_f64(&w, ID_DURATION, 240.0)
	mw_elem_str(&w, ID_MUXING_APP, "glorp-webm-mux")
	mw_end_master_2b(&w, info_p)

	// Tracks
	trks_p := mw_begin_master_2b(&w, ID_TRACKS)
	// Track 1: Video
	t1_p := mw_begin_master_2b(&w, ID_TRACK_ENTRY)
	mw_elem_uint(&w, ID_TRACK_NUMBER, 1)
	mw_elem_uint(&w, ID_TRACK_UID, 0x10102020)
	mw_elem_uint(&w, ID_TRACK_TYPE, 1)
	mw_elem_str(&w, ID_CODEC_ID, doc_type == "webm" ? "V_VP9" : "V_MPEGH/ISO/HEVC")
	v_p := mw_begin_master_2b(&w, ID_VIDEO)
	mw_elem_uint(&w, ID_PIXEL_WIDTH, 1920)
	mw_elem_uint(&w, ID_PIXEL_HEIGHT, 1080)
	mw_end_master_2b(&w, v_p)
	mw_end_master_2b(&w, t1_p)

	// Track 2: Audio
	t2_p := mw_begin_master_2b(&w, ID_TRACK_ENTRY)
	mw_elem_uint(&w, ID_TRACK_NUMBER, 2)
	mw_elem_uint(&w, ID_TRACK_UID, 0x30304040)
	mw_elem_uint(&w, ID_TRACK_TYPE, 2)
	mw_elem_str(&w, ID_CODEC_ID, doc_type == "webm" ? "A_OPUS" : "A_AAC")
	fill_synth_frame(scratch[:19], 42)
	mw_id(&w, ID_CODEC_PRIVATE)
	mw_vint_size_u64(&w, 19)
	mw_bytes(&w, scratch[:19])
	a_p := mw_begin_master_2b(&w, ID_AUDIO)
	mw_elem_f64(&w, ID_SAMPLING_FREQ, 48000.0)
	mw_elem_uint(&w, ID_CHANNELS, 2)
	mw_end_master_2b(&w, a_p)
	mw_end_master_2b(&w, t2_p)
	mw_end_master_2b(&w, trks_p)

	// 3 Clusters with mixed SimpleBlock (un-laced, Xiph, Fixed, EBML) + BlockGroup
	for c := 0; c < 4; c += 1 {
		cl_p := -1
		if c == 1 && unknown_seg {
			mw_id(&w, ID_CLUSTER)
			mw_unknown_size_8(&w)
		} else {
			cl_p = mw_begin_master_2b(&w, ID_CLUSTER)
		}
		mw_elem_uint(&w, ID_CLUSTER_TIMECODE, u64(c * 1000))

		fill_synth_frame(scratch[:240], u32(c * 100 + 1))
		mw_write_simple_block_single(&w, 1, 0, true, scratch[:240])

		fill_synth_frame(s0[:], u32(c * 100 + 2))
		fill_synth_frame(s1[:], u32(c * 100 + 3))
		fill_synth_frame(s2[:], u32(c * 100 + 4))
		mw_write_simple_block_xiph(&w, 2, 20, s0[:], s1[:], s2[:])

		fill_synth_frame(s3[:], u32(c * 100 + 5))
		mw_write_simple_block_fixed(&w, 2, 80, s3[:], s3[:], s3[:], s3[:])

		mw_write_simple_block_ebml(&w, 1, 160, false, s0[:96], s1[:180], s2[:72])

		// BlockGroup with Block + BlockDuration
		bg_p := mw_begin_master_2b(&w, ID_BLOCK_GROUP)
		mw_id(&w, ID_BLOCK)
		blk_sz := mw_begin_master_2b_raw(&w)
		mw_write_block_hdr(&w, 1, 200, 0x00)
		mw_bytes(&w, scratch[:140])
		mw_end_master_2b(&w, blk_sz)
		mw_elem_uint(&w, ID_BLOCK_DURATION, 33)
		mw_end_master_2b(&w, bg_p)

		if cl_p >= 0 {
			mw_end_master_2b(&w, cl_p)
		}
	}

	// Cues
	cues_p := mw_begin_master_2b(&w, ID_CUES)
	for q := 0; q < 2; q += 1 {
		cp_p := mw_begin_master_2b(&w, ID_CUE_POINT)
		mw_elem_uint(&w, ID_CUE_TIME, u64(q * 1000))
		tp_p := mw_begin_master_2b(&w, ID_CUE_TRACK_POS)
		mw_elem_uint(&w, ID_CUE_TRACK, 1)
		mw_elem_uint(&w, ID_CUE_CLUSTER_POS, u64(512 + q * 1500))
		mw_end_master_2b(&w, tp_p)
		mw_end_master_2b(&w, cp_p)
	}
	mw_end_master_2b(&w, cues_p)

	if seg_p >= 0 {
		mw_end_master_2b(&w, seg_p)
	}
	return w.len
}
