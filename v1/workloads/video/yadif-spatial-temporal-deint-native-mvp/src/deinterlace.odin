package main

import "core:simd"

// Compute combing artifact energy on luma plane using SIMD128 + saturating float-to-int
// Comb energy = sum(|row[y] - (row[y-1]+row[y+1])/2| * comb_weight)
compute_comb_metric :: proc "contextless" (frame: ^YuvFrame) -> u64 #no_bounds_check {
	total := u64(0)
	zero_f := F32x4{0, 0, 0, 0}
	max_f := F32x4{255.0, 255.0, 255.0, 255.0}
	scale_f := F32x4{1.25, 1.25, 1.25, 1.25}

	for y := 1; y < HEIGHT - 1; y += 1 {
		r_prev := (y - 1) * WIDTH
		r_curr := y * WIDTH
		r_next := (y + 1) * WIDTH
		x := 0
		for ; x + 4 <= WIDTH; x += 4 {
			c0 := i32(frame.y[r_curr + x + 0]) - ((i32(frame.y[r_prev + x + 0]) + i32(frame.y[r_next + x + 0])) >> 1)
			c1 := i32(frame.y[r_curr + x + 1]) - ((i32(frame.y[r_prev + x + 1]) + i32(frame.y[r_next + x + 1])) >> 1)
			c2 := i32(frame.y[r_curr + x + 2]) - ((i32(frame.y[r_prev + x + 2]) + i32(frame.y[r_next + x + 2])) >> 1)
			c3 := i32(frame.y[r_curr + x + 3]) - ((i32(frame.y[r_prev + x + 3]) + i32(frame.y[r_next + x + 3])) >> 1)
			fv := F32x4{f32(abs_i32(c0)), f32(abs_i32(c1)), f32(abs_i32(c2)), f32(abs_i32(c3))} * scale_f
			clamped := simd.clamp(fv, zero_f, max_f)
			// Saturating float-to-int lane conversion
			iv := I32x4{i32(simd.extract(clamped, 0)), i32(simd.extract(clamped, 1)), i32(simd.extract(clamped, 2)), i32(simd.extract(clamped, 3))}
			arr := simd.to_array(iv)
			total += u64(arr[0] + arr[1] + arr[2] + arr[3])
		}
	}
	return total
}

compute_sad_vs_ref :: proc "contextless" (deint: ^YuvFrame, ref: ^YuvFrame) -> u64 #no_bounds_check {
	sad := u64(0)
	for i := 0; i < Y_LEN; i += 1 {
		sad += u64(abs_i32(i32(deint.y[i]) - i32(ref.y[i])))
	}
	return sad
}

yadif_deinterlace_frame :: proc "contextless" (
	prev_f: ^YuvFrame,
	cur_f: ^YuvFrame,
	next_f: ^YuvFrame,
	out_f: ^YuvFrame,
	parity: FieldParity,
	mode: YadifMode,
	stats: ^DeintStats,
) #no_bounds_check {
	yadif_filter_plane(&out_f.y[0], &prev_f.y[0], &cur_f.y[0], &next_f.y[0], WIDTH, HEIGHT, parity, mode, stats)
	yadif_filter_plane(&out_f.u[0], &prev_f.u[0], &cur_f.u[0], &next_f.u[0], UV_W, UV_H, parity, mode, stats)
	yadif_filter_plane(&out_f.v[0], &prev_f.v[0], &cur_f.v[0], &next_f.v[0], UV_W, UV_H, parity, mode, stats)
}

hash_yuv_frame :: proc "contextless" (h_in: u64, f: ^YuvFrame) -> u64 #no_bounds_check {
	h := h_in
	y_sum := u64(0)
	for i := 0; i < Y_LEN; i += 1 {
		y_sum += u64(f.y[i])
		if (i & 15) == 0 {
			h = fnv1a64(h, u64(f.y[i]))
		}
	}
	u_sum := u64(0)
	v_sum := u64(0)
	for i := 0; i < UV_LEN; i += 1 {
		u_sum += u64(f.u[i])
		v_sum += u64(f.v[i])
		if (i & 7) == 0 {
			h = fnv1a64(h, u64(f.u[i]) | (u64(f.v[i]) << 8))
		}
	}
	h = fnv1a64(h, y_sum)
	h = fnv1a64(h, u_sum)
	h = fnv1a64(h, v_sum)
	return h
}
