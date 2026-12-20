package main

// Renders a QrMatrix onto a 160x160 grayscale camera image using perspective homography,
// uneven illumination shading, slight optical blur, and physical module damage so RS must repair errors.
render_qr_camera_scene :: proc "contextless" (
	scene_id: int,
	q: ^QrMatrix,
	img_out: ^[N_PIX]u8,
) {
	n := f32(q.dim)
	// Map image pixel (px, py) back into QR module space (mx, my) via inverse homography
	// We define forward canonical->image points for each scene, then invert cleanly.
	dst_pts: [4]Point2f
	if scene_id == 0 {
		// Version 1: gentle rotation + perspective keystone
		dst_pts = [4]Point2f{
			{24.0, 26.0},
			{132.0, 32.0},
			{18.0, 134.0},
			{136.0, 138.0},
		}
	} else if scene_id == 1 {
		// Version 2: tilted + skewed camera viewpoint
		dst_pts = [4]Point2f{
			{30.0, 18.0},
			{140.0, 34.0},
			{16.0, 128.0},
			{132.0, 144.0},
		}
	} else {
		// Version 3: reverse keystone + slight scale shift
		dst_pts = [4]Point2f{
			{18.0, 28.0},
			{136.0, 18.0},
			{24.0, 140.0},
			{142.0, 132.0},
		}
	}

	// Canonical QR outer corners (-1..n+1 quiet zone border included in mapping 0..n)
	src_pts := [4]Point2f{
		{0.0, 0.0},
		{n, 0.0},
		{0.0, n},
		{n, n},
	}

	// Solve H: image -> qr_grid (so backward sampling is exact)
	h_inv, ok := solve_homography_4pt(dst_pts[:], src_pts[:])
	if !ok { return }

	// Inject deterministic module-level damage blobs inside the data area (away from finders/format)
	// so Reed-Solomon error correction is actively exercised!
	damaged: [MAX_QR_DIM * MAX_QR_DIM]u8
	for i in 0..<(q.dim * q.dim) {
		damaged[i] = q.mods[i]
	}

	// Flip 3 isolated data modules in safe interior data area (rows 9..dim-9, cols 9..dim-9)
	dim := q.dim
	flip_coords := [3][2]int{
		{dim - 4, dim - 2},
		{dim - 6, dim - 3},
		{10, dim - 4},
	}
	for k in 0..<3 {
		r := flip_coords[k][0]
		c := flip_coords[k][1]
		if k == 2 && scene_id == 0 {
			// Keep V1 within <= 3 byte errors (max t=5)
		}
		if r >= 0 && r < dim && c >= 0 && c < dim && q.func[r * dim + c] == 0 {
			damaged[r * dim + c] ~= 1
		}
	}

	// Rasterize with 2x2 subpixel supersampling + uneven lighting gradient
	tmp: [N_PIX]u8
	for py in 0..<IMG_H {
		for px in 0..<IMG_W {
			acc: f32 = 0.0
			for sy in 0..<2 {
				for sx in 0..<2 {
					ix := f64(px) + 0.25 + 0.5 * f64(sx)
					iy := f64(py) + 0.25 + 0.5 * f64(sy)
					w := h_inv.m[6] * ix + h_inv.m[7] * iy + h_inv.m[8]
					mx := (h_inv.m[0] * ix + h_inv.m[1] * iy + h_inv.m[2]) / w
					my := (h_inv.m[3] * ix + h_inv.m[4] * iy + h_inv.m[5]) / w

					is_dark := false
					if mx >= 0.0 && mx < f64(dim) && my >= 0.0 && my < f64(dim) {
						c := int(mx)
						r := int(my)
						is_dark = damaged[r * dim + c] != 0
					}
					acc += is_dark ? 28.0 : 228.0
				}
			}

			// Illumination ramp across scene
			fx := f32(px) / f32(IMG_W)
			fy := f32(py) / f32(IMG_H)
			illum := 0.78 + 0.30 * fx - 0.12 * fy
			val := i32(acc * 0.25 * illum + 0.5)
			if val < 8 { val = 8 }
			if val > 248 { val = 248 }
			tmp[py * IMG_W + px] = u8(val)
		}
	}

	// Slight 3x3 optical blur [1,2,1; 2,4,2; 1,2,1]/16
	for py in 0..<IMG_H {
		ym := py > 0 ? py - 1 : 0
		yp := py + 1 < IMG_H ? py + 1 : IMG_H - 1
		for px in 0..<IMG_W {
			xm := px > 0 ? px - 1 : 0
			xp := px + 1 < IMG_W ? px + 1 : IMG_W - 1
			s := i32(tmp[ym * IMG_W + xm]) + 2*i32(tmp[ym * IMG_W + px]) + i32(tmp[ym * IMG_W + xp]) +
			     2*i32(tmp[py * IMG_W + xm]) + 4*i32(tmp[py * IMG_W + px]) + 2*i32(tmp[py * IMG_W + xp]) +
			     i32(tmp[yp * IMG_W + xm]) + 2*i32(tmp[yp * IMG_W + px]) + i32(tmp[yp * IMG_W + xp])
			img_out[py * IMG_W + px] = u8((s + 8) >> 4)
		}
	}
}
