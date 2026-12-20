package main

import "core:simd"

IMG_W :: 48
IMG_H :: 48
SPP :: 16
MAX_BOUNCES :: 5

RenderStats :: struct {
	total_rays:      u64,
	nee_hits:        u64,
	implicit_hits:   u64,
	avg_luminance:   f32,
}

// Compute solid-angle PDF of sampling a specific area light from shading point p along dir wi
light_solid_angle_pdf :: #force_inline proc "contextless" (light: AreaLight, hit_t: f32, wi: Vec3) -> f32 {
	cos_l := v3_dot(light.normal, -wi)
	if cos_l <= 1e-6 do return 0.0
	return (hit_t * hit_t) / (light.area * cos_l) * light.pmf
}

// Sample a point on an area light via discrete power-weighted CDF for Next Event Estimation (NEE)
sample_area_light :: proc "contextless" (
	s: ^Scene,
	rng: ^Pcg32,
) -> (light_idx: i32, pt: Vec3, normal: Vec3, radiance: Vec3, area_pdf: f32) {
	u_sel := pcg_f32(rng)
	lid: i32 = 0
	for i: i32 = 0; i < s.light_count; i += 1 {
		if u_sel <= s.lights[i].cdf_hi {
			lid = i
			break
		}
	}
	l := s.lights[lid]
	su := pcg_f32(rng)
	sv := pcg_f32(rng)
	pt = l.origin + l.edge_u * su + l.edge_v * sv
	normal = l.normal
	radiance = l.radiance
	area_pdf = l.pmf / max_f32(l.area, 1e-8)
	return lid, pt, normal, radiance, area_pdf
}

// Unbiased Monte Carlo Path Tracer with Next Event Estimation (NEE) & Veach Balance-Heuristic MIS
trace_path_nee_mis :: proc "contextless" (
	bvh: ^Bvh,
	s: ^Scene,
	disp: ^BsdfDispatch,
	ray_in: Ray,
	rng: ^Pcg32,
	stats: ^RenderStats,
) -> Vec3 {
	ray := ray_in
	radiance := Vec3{0, 0, 0}
	throughput := Vec3{1, 1, 1}
	prev_bsdf_pdf: f32 = 0.0

	for depth := 0; depth < MAX_BOUNCES; depth += 1 {
		stats.total_rays += 1
		hit := bvh_intersect(bvh, s, ray, 1e-3, 1e20)
		if !hit.hit {
			break
		}

		mat := s.mats[hit.mat_id]

		// 1. Implicit Light Hit (BSDF-sampled ray hits an area light)
		if mat.kind == MAT_EMISSIVE {
			if depth == 0 {
				radiance += throughput * mat.emission
			} else if hit.light_id >= 0 {
				l := s.lights[hit.light_id]
				// Only count front-facing emission with Veach balance-heuristic MIS weight
				if v3_dot(l.normal, -ray.dir) > 1e-6 {
					p_light := light_solid_angle_pdf(l, hit.t, ray.dir)
					w_mis := mis_balance(prev_bsdf_pdf, p_light)
					radiance += throughput * mat.emission * w_mis
					stats.implicit_hits += 1
				}
			}
			break
		}

		wo := -ray.dir
		onb := onb_from_normal(hit.normal)
		shade_orig := hit.pos + hit.normal * 1e-3

		// 2. Next Event Estimation (NEE): Direct Area-Light Sampling with Veach MIS Balance
		if s.light_count > 0 {
			_, lpt, ln, lrad, area_pdf := sample_area_light(s, rng)
			to_light := lpt - shade_orig
			dist2 := v3_len_sq(to_light)
			dist := sqrt_f32(dist2)
			if dist > 1e-4 {
				wi := to_light * (1.0 / dist)
				cos_surf := v3_dot(hit.normal, wi)
				cos_light := v3_dot(ln, -wi)
				if cos_surf > 1e-5 && cos_light > 1e-5 {
					shadow_ray := make_ray(shade_orig, wi)
					stats.total_rays += 1
					if !bvh_occluded(bvh, s, shadow_ray, 1e-4, dist - 2e-3) {
						p_light_sa := area_pdf * dist2 / cos_light
						f, p_bsdf := disp.eval_fns[mat.kind](mat, onb, wo, wi)
						if p_light_sa > 1e-8 && v3_max_comp(f) > 0.0 {
							w_mis := mis_balance(p_light_sa, p_bsdf)
							contrib := throughput * lrad * f * (cos_surf * w_mis / p_light_sa)
							// Soft firefly clamp only on extreme singularities (> 25.0)
							mc := v3_max_comp(contrib)
							if mc > 25.0 {
								contrib *= 25.0 / mc
							}
							radiance += contrib
							stats.nee_hits += 1
						}
					}
				}
			}
		}

		// 3. Indirect Bounce via BSDF Importance Sampling (Cosine / GGX / Mixture)
		u1 := pcg_f32(rng)
		u2 := pcg_f32(rng)
		u3 := pcg_f32(rng)
		wi, f, p_bsdf, ok := disp.sample_fns[mat.kind](mat, onb, wo, u1, u2, u3)
		if !ok || p_bsdf <= 1e-7 {
			break
		}

		cos_i := max_f32(v3_dot(hit.normal, wi), 0.0)
		if cos_i <= 1e-6 do break

		throughput *= f * (cos_i / p_bsdf)
		prev_bsdf_pdf = p_bsdf

		// 4. Unbiased Russian Roulette termination after depth 2
		if depth >= 2 {
			p_survive := clamp_f32(v3_max_comp(throughput), 0.05, 0.95)
			if pcg_f32(rng) > p_survive {
				break
			}
			throughput *= 1.0 / p_survive
		}

		ray = make_ray(shade_orig, wi)
	}

	return radiance
}

render_frame :: proc "contextless" (
	bvh: ^Bvh,
	s: ^Scene,
	disp: ^BsdfDispatch,
	fb_rgb8: ^[IMG_W * IMG_H * 3]u8,
) -> RenderStats {
	stats := RenderStats{}

	cam_pos := Vec3{0.0, 2.0, 5.4}
	cam_fwd := v3_norm(Vec3{0.0, 1.85, 0.0} - cam_pos)
	cam_right := v3_norm(v3_cross(cam_fwd, Vec3{0.0, 1.0, 0.0}))
	cam_up := v3_cross(cam_right, cam_fwd)
	fov_scale: f32 = 0.72 // ~72 deg vertical FOV

	inv_w := 1.0 / f32(IMG_W)
	inv_h := 1.0 / f32(IMG_H)
	inv_spp := 1.0 / f32(SPP)
	lum_sum: f32 = 0.0

	for y := 0; y < IMG_H; y += 1 {
		for x := 0; x < IMG_W; x += 1 {
			px_idx := y * IMG_W + x
			rng := pcg_seed(u64(px_idx) * 0x9E3779B9 + 0x50415448, u64(y * 131 + x + 1))

			acc := Vec3{0, 0, 0}
			for sp := 0; sp < SPP; sp += 1 {
				jx := pcg_f32(&rng)
				jy := pcg_f32(&rng)
				ndc_x := (2.0 * (f32(x) + jx) * inv_w - 1.0) * fov_scale
				ndc_y := (1.0 - 2.0 * (f32(y) + jy) * inv_h) * fov_scale

				dir := v3_norm(cam_fwd + cam_right * ndc_x + cam_up * ndc_y)
				ray := make_ray(cam_pos, dir)
				acc += trace_path_nee_mis(bvh, s, disp, ray, &rng, &stats)
			}

			hdr := acc * inv_spp
			lum_sum += 0.2126 * hdr[0] + 0.7152 * hdr[1] + 0.0722 * hdr[2]

			// SIMD128 ACES Filmic tone-mapping + gamma + saturating float-to-int quantization
			mapped := simd_aces_tonemap_4(F32x4{hdr[0], hdr[1], hdr[2], 0.0})
			arr := simd.to_array(mapped)
			base := px_idx * 3
			fb_rgb8[base + 0] = u8(clamp_f32(arr[0] * 255.0 + 0.5, 0.0, 255.0))
			fb_rgb8[base + 1] = u8(clamp_f32(arr[1] * 255.0 + 0.5, 0.0, 255.0))
			fb_rgb8[base + 2] = u8(clamp_f32(arr[2] * 255.0 + 0.5, 0.0, 255.0))
		}
	}

	stats.avg_luminance = lum_sum / f32(IMG_W * IMG_H)
	return stats
}
