package main

KERNEL_SAMPLES :: 16
NOISE_TILE :: 4

SSAOBuffers :: struct {
	kernel:  [KERNEL_SAMPLES]Vec3,
	noise:   [NOISE_TILE * NOISE_TILE]Vec3,
	raw_ao:  [GBUF_PIXELS]f32,
	temp_ao: [GBUF_PIXELS]f32,
	blur_ao: [GBUF_PIXELS]f32,
}

halton :: proc "contextless" (index, base: u32) -> f32 {
	f: f32 = 1.0
	r: f32 = 0.0
	i := index
	b := f32(base)
	for i > 0 {
		f /= b
		r += f * f32(i % base)
		i /= base
	}
	return r
}

init_ssao_kernel_and_noise :: proc "contextless" (s: ^SSAOBuffers) {
	// 16-sample cosine-distributed tangent-space hemisphere kernel with accelerating scale
	for i in 0 ..< KERNEL_SAMPLES {
		u1 := halton(u32(i + 1), 2)
		u2 := halton(u32(i + 1), 3)
		phi := u1 * 6.28318530718
		cos_theta := sqrt_f32(1.0 - u2)
		sin_theta := sqrt_f32(u2)

		dir := v3_norm(Vec3{
			cos_f32(phi) * sin_theta,
			sin_f32(phi) * sin_theta,
			max_f32(cos_theta, 0.08),
		})
		t := f32(i) / f32(KERNEL_SAMPLES)
		scale := lerp_f32(0.1, 1.0, t * t)
		s.kernel[i] = dir * scale
	}

	// 4x4 tiled XY rotation vectors for TBN Gram-Schmidt reorientation
	rng: u64 = 0x9e3779b97f4a7c15
	for i in 0 ..< NOISE_TILE * NOISE_TILE {
		rng = rng * 6364136223846793005 + 1442695040888963407
		a := f32((rng >> 32) & 0xFFFF) / 65536.0 * 6.28318530718
		s.noise[i] = Vec3{cos_f32(a), sin_f32(a), 0.0}
	}
}

compute_ssao :: proc "contextless" (g: ^GBuffer, s: ^SSAOBuffers, radius, bias: f32) {
	for py in 0 ..< GBUF_H {
		v := (f32(py) + 0.5) / f32(GBUF_H)
		for px in 0 ..< GBUF_W {
			u := (f32(px) + 0.5) / f32(GBUF_W)
			idx := py * GBUF_W + px

			ndc01 := g.depth[idx]
			if ndc01 >= 0.999 {
				s.raw_ao[idx] = 1.0
				continue
			}

			frag_pos := reconstruct_view_pos(u, v, ndc01)
			normal := g.normal[idx]

			noise_idx := (py & 3) * NOISE_TILE + (px & 3)
			rvec := s.noise[noise_idx]

			// Gram-Schmidt orthonormal TBN basis aligned to view-space normal
			proj := v3_dot(rvec, normal)
			tan_raw := rvec - normal * proj
			if v3_dot(tan_raw, tan_raw) < 1e-6 {
				// Fallback orthogonal vector if rvec is collinear with normal
				fallback := abs_f32(normal[0]) < 0.8 ? Vec3{1.0, 0.0, 0.0} : Vec3{0.0, 1.0, 0.0}
				tan_raw = fallback - normal * v3_dot(fallback, normal)
			}
			tangent := v3_norm(tan_raw)
			bitangent := v3_cross(normal, tangent)

			occlusion: f32 = 0.0
			for k in 0 ..< KERNEL_SAMPLES {
				ks := s.kernel[k]
				sample_vec := tangent * ks[0] + bitangent * ks[1] + normal * ks[2]
				sample_pos := frag_pos + sample_vec * radius

				su, sv := project_view_to_uv(sample_pos)
				sx := clamp_f32(su * f32(GBUF_W), 0.0, f32(GBUF_W - 1))
				sy := clamp_f32(sv * f32(GBUF_H), 0.0, f32(GBUF_H - 1))
				sidx := int(sy) * GBUF_W + int(sx)

				sample_depth := g.view_z[sidx] // negative forward; larger means closer to camera
				range_check := smoothstep_f32(0.0, 1.0, radius / max_f32(abs_f32(frag_pos[2] - sample_depth), 1e-4))
				if sample_depth >= sample_pos[2] + bias {
					occlusion += range_check
				}
			}

			ao := 1.0 - (occlusion / f32(KERNEL_SAMPLES))
			s.raw_ao[idx] = clamp_f32(ao, 0.0, 1.0)
		}
	}
}

// 5x5 edge-preserving depth + normal bilateral blur
bilateral_blur_ssao :: proc "contextless" (g: ^GBuffer, s: ^SSAOBuffers) {
	SPATIAL_W := [5]f32{0.0625, 0.25, 0.375, 0.25, 0.0625}

	// Horizontal pass: raw_ao -> temp_ao
	for py in 0 ..< GBUF_H {
		for px in 0 ..< GBUF_W {
			cidx := py * GBUF_W + px
			cz := g.view_z[cidx]
			cn := g.normal[cidx]
			sum: f32 = 0.0
			wsum: f32 = 0.0

			for dx in -2 ..= 2 {
				nx := px + dx
				if nx < 0 do nx = 0
				if nx >= GBUF_W do nx = GBUF_W - 1
				nidx := py * GBUF_W + nx

				dz := abs_f32(cz - g.view_z[nidx])
				dw := exp_f32(-dz * 6.0)
				ndot := max_f32(v3_dot(cn, g.normal[nidx]), 0.0)
				nw := ndot * ndot * ndot * ndot
				w := SPATIAL_W[dx + 2] * dw * nw
				sum += s.raw_ao[nidx] * w
				wsum += w
			}
			s.temp_ao[cidx] = wsum > 1e-6 ? (sum / wsum) : s.raw_ao[cidx]
		}
	}

	// Vertical pass: temp_ao -> blur_ao
	for py in 0 ..< GBUF_H {
		for px in 0 ..< GBUF_W {
			cidx := py * GBUF_W + px
			cz := g.view_z[cidx]
			cn := g.normal[cidx]
			sum: f32 = 0.0
			wsum: f32 = 0.0

			for dy in -2 ..= 2 {
				ny := py + dy
				if ny < 0 do ny = 0
				if ny >= GBUF_H do ny = GBUF_H - 1
				nidx := ny * GBUF_W + px

				dz := abs_f32(cz - g.view_z[nidx])
				dw := exp_f32(-dz * 6.0)
				ndot := max_f32(v3_dot(cn, g.normal[nidx]), 0.0)
				nw := ndot * ndot * ndot * ndot
				w := SPATIAL_W[dy + 2] * dw * nw
				sum += s.temp_ao[nidx] * w
				wsum += w
			}
			s.blur_ao[cidx] = wsum > 1e-6 ? (sum / wsum) : s.temp_ao[cidx]
		}
	}
}
