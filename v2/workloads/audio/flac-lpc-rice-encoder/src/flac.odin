package main

SubframeMode :: enum {
	CONSTANT,
	VERBATIM,
	FIXED,
	LPC,
}

SubframeCandidate :: struct {
	mode:        SubframeMode,
	order:       int,
	qlp_shift:   int,
	qlp:         [MAX_LPC_ORDER]i32,
	porder:      int,
	rice_params: [MAX_PARTITIONS]u32,
	residuals:   [MAX_BLOCK]i32,
	total_bits:  u32,
}

FlacEncoderState :: struct {
	hann:      [MAX_BLOCK]f32,
	wsig:      [MAX_BLOCK + 8]f32,
	autoc:     [MAX_LPC_ORDER + 1]f32,
	lpc_table: [MAX_LPC_ORDER][MAX_LPC_ORDER]f32,
	lpc_err:   [MAX_LPC_ORDER + 1]f32,
	mid_buf:   [MAX_BLOCK]i32,
	side_buf:  [MAX_BLOCK]i32,
	cand_best: SubframeCandidate,
	cand_tmp:  SubframeCandidate,
	cand_l:    SubframeCandidate,
	cand_r:    SubframeCandidate,
	cand_m:    SubframeCandidate,
	cand_s:    SubframeCandidate,
	dec_l:     [MAX_BLOCK]i32,
	dec_r:     [MAX_BLOCK]i32,
}

flac_write_streaminfo :: proc "contextless" (bw: ^BitWriter, sample_rate: u32, channels: u32, bps: u32, total_samples: u64) {
	// "fLaC" magic
	bw_write_bits(bw, 0x664C6143, 32)
	// Metadata block header: last=1, type=0 (STREAMINFO), length=34
	bw_write_bits(bw, 1, 1)
	bw_write_bits(bw, 0, 7)
	bw_write_bits(bw, 34, 24)
	// min_blocksize, max_blocksize (512)
	bw_write_bits(bw, MAX_BLOCK, 16)
	bw_write_bits(bw, MAX_BLOCK, 16)
	// min_framesize, max_framesize (0 = unknown)
	bw_write_bits(bw, 0, 24)
	bw_write_bits(bw, 0, 24)
	// sample_rate (20b), channels-1 (3b), bps-1 (5b), total_samples (36b)
	bw_write_bits(bw, u64(sample_rate), 20)
	bw_write_bits(bw, u64(channels - 1), 3)
	bw_write_bits(bw, u64(bps - 1), 5)
	bw_write_bits(bw, total_samples, 36)
	// MD5 signature (128 bits zeroed)
	bw_write_bits(bw, 0, 64)
	bw_write_bits(bw, 0, 64)
}

evaluate_subframe :: proc "contextless" (
	st: ^FlacEncoderState,
	samples: []i32,
	sub_bps: u32,
	best: ^SubframeCandidate,
) {
	n := len(samples)
	tmp := &st.cand_tmp

	// 1. Check CONSTANT
	is_const := true
	first := samples[0]
	for i := 1; i < n; i += 1 {
		if samples[i] != first {
			is_const = false
			break
		}
	}
	if is_const {
		best.mode = .CONSTANT
		best.order = 0
		best.total_bits = 8 + sub_bps
		return
	}

	// Start with VERBATIM baseline
	best.mode = .VERBATIM
	best.order = 0
	best.total_bits = 8 + u32(n) * sub_bps

	// 2. Try FIXED predictors 0..4
	for order := 0; order <= 4; order += 1 {
		compute_fixed_residual(samples, order, tmp.residuals[:])
		porder, rbits := choose_best_rice(tmp.residuals[:n - order], n, order, &tmp.rice_params)
		total := 8 + u32(order) * sub_bps + rbits
		if total < best.total_bits {
			best.mode = .FIXED
			best.order = order
			best.porder = porder
			best.total_bits = total
			num_parts := 1 << u32(porder)
			for p := 0; p < num_parts; p += 1 {
				best.rice_params[p] = tmp.rice_params[p]
			}
			for i := 0; i < n - order; i += 1 {
				best.residuals[i] = tmp.residuals[i]
			}
		}
	}

	// 3. Autocorrelation + Levinson-Durbin LPC predictors 1..MAX_LPC_ORDER
	compute_autocorrelation(samples, &st.hann, &st.wsig, &st.autoc, MAX_LPC_ORDER)
	max_valid := levinson_durbin(&st.autoc, &st.lpc_table, &st.lpc_err, MAX_LPC_ORDER)

	// Evaluate best candidate LPC orders (2, 4, 6, 8, 10, 12, and min-MDL order)
	for order := 2; order <= max_valid; order += 2 {
		shift, q_ok := quantize_lpc_coeffs(st.lpc_table[order - 1][:order], order, &tmp.qlp)
		if !q_ok {
			continue
		}
		compute_lpc_residual(samples, order, &tmp.qlp, shift, tmp.residuals[:])
		porder, rbits := choose_best_rice(tmp.residuals[:n - order], n, order, &tmp.rice_params)
		header_bits := 8 + u32(order) * sub_bps + 4 + 5 + u32(order) * QLP_PRECISION
		total := header_bits + rbits
		if total < best.total_bits {
			best.mode = .LPC
			best.order = order
			best.qlp_shift = shift
			best.porder = porder
			best.total_bits = total
			for j := 0; j < order; j += 1 {
				best.qlp[j] = tmp.qlp[j]
			}
			num_parts := 1 << u32(porder)
			for p := 0; p < num_parts; p += 1 {
				best.rice_params[p] = tmp.rice_params[p]
			}
			for i := 0; i < n - order; i += 1 {
				best.residuals[i] = tmp.residuals[i]
			}
		}
	}
}

write_rice_block :: proc "contextless" (
	bw: ^BitWriter,
	cand: ^SubframeCandidate,
	block_size: int,
) {
	// Coding method 00 (4-bit Rice parameter), 4-bit partition order
	bw_write_bits(bw, 0, 2)
	bw_write_bits(bw, u64(cand.porder), 4)

	num_parts := 1 << u32(cand.porder)
	part_len := block_size >> u32(cand.porder)
	res_idx := 0
	for p := 0; p < num_parts; p += 1 {
		k := cand.rice_params[p]
		bw_write_bits(bw, u64(k), 4)
		cnt := part_len - cand.order if p == 0 else part_len
		for j := 0; j < cnt; j += 1 {
			bw_write_rice(bw, cand.residuals[res_idx], k)
			res_idx += 1
		}
	}
}

write_subframe :: proc "contextless" (
	bw: ^BitWriter,
	samples: []i32,
	sub_bps: u32,
	cand: ^SubframeCandidate,
) {
	switch cand.mode {
	case .CONSTANT:
		bw_write_bits(bw, 0b00000000, 8)
		bw_write_signed(bw, samples[0], sub_bps)
	case .VERBATIM:
		bw_write_bits(bw, 0b00000010, 8)
		for i := 0; i < len(samples); i += 1 {
			bw_write_signed(bw, samples[i], sub_bps)
		}
	case .FIXED:
		type_byte := u64(0x10 | (u32(cand.order) << 1))
		bw_write_bits(bw, type_byte, 8)
		for i := 0; i < cand.order; i += 1 {
			bw_write_signed(bw, samples[i], sub_bps)
		}
		write_rice_block(bw, cand, len(samples))
	case .LPC:
		type_byte := u64(0x40 | (u32(cand.order - 1) << 1))
		bw_write_bits(bw, type_byte, 8)
		for i := 0; i < cand.order; i += 1 {
			bw_write_signed(bw, samples[i], sub_bps)
		}
		bw_write_bits(bw, QLP_PRECISION - 1, 4)
		bw_write_signed(bw, i32(cand.qlp_shift), 5)
		for j := 0; j < cand.order; j += 1 {
			bw_write_signed(bw, cand.qlp[j], QLP_PRECISION)
		}
		write_rice_block(bw, cand, len(samples))
	}
}

copy_candidate :: proc "contextless" (dst: ^SubframeCandidate, src: ^SubframeCandidate, n: int) {
	dst.mode = src.mode
	dst.order = src.order
	dst.qlp_shift = src.qlp_shift
	dst.porder = src.porder
	dst.total_bits = src.total_bits
	for j := 0; j < src.order && j < MAX_LPC_ORDER; j += 1 {
		dst.qlp[j] = src.qlp[j]
	}
	num_parts := 1 << u32(src.porder)
	for p := 0; p < num_parts; p += 1 {
		dst.rice_params[p] = src.rice_params[p]
	}
	res_cnt := n - src.order
	for i := 0; i < res_cnt && i < MAX_BLOCK; i += 1 {
		dst.residuals[i] = src.residuals[i]
	}
}

flac_encode_stereo_frame :: proc "contextless" (
	st: ^FlacEncoderState,
	bw: ^BitWriter,
	left: []i32,
	right: []i32,
	frame_num: u32,
	bps: u32,
) -> (frame_start: int, frame_end: int) {
	n := len(left)
	frame_start = bw.byte_pos

	// Evaluate independent L/R
	evaluate_subframe(st, left, bps, &st.cand_best)
	copy_candidate(&st.cand_l, &st.cand_best, n)
	evaluate_subframe(st, right, bps, &st.cand_best)
	copy_candidate(&st.cand_r, &st.cand_best, n)
	lr_bits := st.cand_l.total_bits + st.cand_r.total_bits

	// Evaluate Mid-Side stereo
	for i := 0; i < n; i += 1 {
		l := left[i]
		r := right[i]
		st.mid_buf[i] = (l + r) >> 1
		st.side_buf[i] = l - r
	}
	evaluate_subframe(st, st.mid_buf[:n], bps, &st.cand_best)
	copy_candidate(&st.cand_m, &st.cand_best, n)
	evaluate_subframe(st, st.side_buf[:n], bps + 1, &st.cand_best)
	copy_candidate(&st.cand_s, &st.cand_best, n)
	ms_bits := st.cand_m.total_bits + st.cand_s.total_bits

	use_ms := ms_bits < lr_bits
	chan_assign: u64 = 0b1010 if use_ms else 0b0001 // 10=mid-side, 1=independent 2ch
	bps_code: u64 = 0b100 if bps == 16 else 0b110   // 4=16-bit, 6=24-bit

	// Write frame header
	bw_write_bits(bw, 0x3FFE, 14) // sync
	bw_write_bits(bw, 0, 1)       // reserved
	bw_write_bits(bw, 0, 1)       // fixed blocksize strategy
	bw_write_bits(bw, 0b1010, 4)  // 512 samples
	bw_write_bits(bw, 0b1001, 4)  // 44100 Hz
	bw_write_bits(bw, chan_assign, 4)
	bw_write_bits(bw, bps_code, 3)
	bw_write_bits(bw, 0, 1)       // reserved
	bw_write_utf8_u32(bw, frame_num)
	bw_align_byte(bw)

	hdr_crc := crc8_compute(bw.buf[frame_start:bw.byte_pos])
	bw_write_bits(bw, u64(hdr_crc), 8)

	if use_ms {
		write_subframe(bw, st.mid_buf[:n], bps, &st.cand_m)
		write_subframe(bw, st.side_buf[:n], bps + 1, &st.cand_s)
	} else {
		write_subframe(bw, left, bps, &st.cand_l)
		write_subframe(bw, right, bps, &st.cand_r)
	}
	bw_align_byte(bw)

	fcrc := crc16_compute(bw.buf[frame_start:bw.byte_pos])
	bw_write_bits(bw, u64(fcrc), 16)
	frame_end = bw.byte_pos
	return frame_start, frame_end
}

decode_rice_into :: proc "contextless" (
	br: ^BitReader,
	order: int,
	n: int,
	out: []i32,
) -> bool {
	method := br_read_bits(br, 2)
	if method != 0 {
		return false
	}
	porder := int(br_read_bits(br, 4))
	num_parts := 1 << u32(porder)
	part_len := n >> u32(porder)
	idx := order
	for p := 0; p < num_parts; p += 1 {
		k := u32(br_read_bits(br, 4))
		cnt := part_len - order if p == 0 else part_len
		for j := 0; j < cnt; j += 1 {
			out[idx] = br_read_rice(br, k)
			idx += 1
		}
	}
	return true
}

decode_subframe :: proc "contextless" (br: ^BitReader, n: int, sub_bps: u32, out: []i32) -> bool {
	pad := br_read_bits(br, 1)
	if pad != 0 {
		return false
	}
	stype := u32(br_read_bits(br, 6))
	wasted := br_read_bits(br, 1)
	if wasted != 0 {
		return false
	}

	if stype == 0 {
		v := br_read_signed(br, sub_bps)
		for i := 0; i < n; i += 1 {
			out[i] = v
		}
		return true
	}
	if stype == 1 {
		for i := 0; i < n; i += 1 {
			out[i] = br_read_signed(br, sub_bps)
		}
		return true
	}
	if (stype >= 8) && (stype <= 12) {
		order := int(stype - 8)
		for i := 0; i < order; i += 1 {
			out[i] = br_read_signed(br, sub_bps)
		}
		if !decode_rice_into(br, order, n, out) {
			return false
		}
		for i := order; i < n; i += 1 {
			r := out[i]
			switch order {
			case 0:
				out[i] = r
			case 1:
				out[i] = r + out[i - 1]
			case 2:
				out[i] = r + 2 * out[i - 1] - out[i - 2]
			case 3:
				out[i] = r + 3 * out[i - 1] - 3 * out[i - 2] + out[i - 3]
			case 4:
				out[i] = r + 4 * out[i - 1] - 6 * out[i - 2] + 4 * out[i - 3] - out[i - 4]
			}
		}
		return true
	}
	if stype >= 32 {
		order := int(stype - 31)
		for i := 0; i < order; i += 1 {
			out[i] = br_read_signed(br, sub_bps)
		}
		qlp_prec := u32(br_read_bits(br, 4)) + 1
		qlp_shift := u32(br_read_signed(br, 5))
		qlp: [32]i32
		for j := 0; j < order; j += 1 {
			qlp[j] = br_read_signed(br, qlp_prec)
		}
		if !decode_rice_into(br, order, n, out) {
			return false
		}
		for i := order; i < n; i += 1 {
			sum: i64 = 0
			for j := 0; j < order; j += 1 {
				sum += i64(qlp[j]) * i64(out[i - 1 - j])
			}
			out[i] = out[i] + i32(sum >> qlp_shift)
		}
		return true
	}
	return false
}

// Verify frame CRC-8, CRC-16, and bit-exact lossless roundtrip against original PCM.
flac_verify_frame :: proc "contextless" (
	st: ^FlacEncoderState,
	frame_bytes: []u8,
	orig_l: []i32,
	orig_r: []i32,
	expected_frame_num: u32,
) -> bool {
	n := len(orig_l)
	if len(frame_bytes) < 8 {
		return false
	}
	// Check frame CRC-16
	got_crc16 := (u16(frame_bytes[len(frame_bytes) - 2]) << 8) | u16(frame_bytes[len(frame_bytes) - 1])
	calc_crc16 := crc16_compute(frame_bytes[:len(frame_bytes) - 2])
	if got_crc16 != calc_crc16 {
		return false
	}

	br := br_init(frame_bytes, 0)
	sync := br_read_bits(&br, 14)
	if sync != 0x3FFE {
		return false
	}
	_ = br_read_bits(&br, 2) // reserved + strategy
	_ = br_read_bits(&br, 4) // block size
	_ = br_read_bits(&br, 4) // sample rate
	chan_assign := br_read_bits(&br, 4)
	bps_code := br_read_bits(&br, 3)
	_ = br_read_bits(&br, 1) // reserved
	fnum := br_read_utf8_u32(&br)
	if fnum != expected_frame_num {
		return false
	}
	br_align_byte(&br)

	hdr_end := br.byte_pos
	hdr_crc := u8(br_read_bits(&br, 8))
	if hdr_crc != crc8_compute(frame_bytes[:hdr_end]) {
		return false
	}

	bps: u32 = 16 if bps_code == 4 else 24
	if chan_assign == 0b1010 {
		if !decode_subframe(&br, n, bps, st.dec_l[:]) {
			return false
		}
		if !decode_subframe(&br, n, bps + 1, st.dec_r[:]) {
			return false
		}
		for i := 0; i < n; i += 1 {
			side := st.dec_r[i]
			mid := (st.dec_l[i] << 1) | (side & 1)
			l := (mid + side) >> 1
			r := (mid - side) >> 1
			if l != orig_l[i] || r != orig_r[i] {
				return false
			}
		}
	} else {
		if !decode_subframe(&br, n, bps, st.dec_l[:]) {
			return false
		}
		if !decode_subframe(&br, n, bps, st.dec_r[:]) {
			return false
		}
		for i := 0; i < n; i += 1 {
			if st.dec_l[i] != orig_l[i] || st.dec_r[i] != orig_r[i] {
				return false
			}
		}
	}
	return true
}
