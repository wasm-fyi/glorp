package main

MAX_TRACE_DEPTH :: 5
RAY_EPS :: 1e-4

TraceStats :: struct {
	primary_rays: u32,
	reflect_rays: u32,
	refract_rays: u32,
	tir_events:   u32,
	shadow_rays:  u32,
	shadow_hits:  u32,
}

HitRecord :: struct {
	hit:        bool,
	t:          f64,
	pos:        Vec3,
	outward_n:  Vec3,
	kind:       MatKind,
	albedo:     Vec3,
	ior:        f64,
	refl:       f64,
	shininess:  int,
}

intersect_scene :: proc "contextless" (s: ^Scene, ro, rd: Vec3, t_min, t_max: f64) -> HitRecord {
	best := HitRecord{hit = false, t = t_max}

	for i in 0 ..< s.num_spheres {
		sp := s.spheres[i]
		oc := v_sub(ro, sp.center)
		b := v_dot(oc, rd)
		c := v_dot(oc, oc) - sp.radius * sp.radius
		disc := b * b - c
		if disc <= 0.0 {
			continue
		}
		sq := sqrt_d(disc)
		t := -b - sq
		if t < t_min || t >= best.t {
			t = -b + sq
		}
		if t >= t_min && t < best.t {
			pos := v_add(ro, v_scale(rd, t))
			n := v_scale(v_sub(pos, sp.center), 1.0 / sp.radius)
			best = HitRecord{
				hit       = true,
				t         = t,
				pos       = pos,
				outward_n = n,
				kind      = sp.kind,
				albedo    = sp.albedo,
				ior       = sp.ior,
				refl      = sp.refl,
				shininess = sp.shininess,
			}
		}
	}

	// Infinite analytical checkerboard plane at y = s.plane_y
	if fabs_d(rd.y) > 1e-6 {
		tp := (s.plane_y - ro.y) / rd.y
		if tp >= t_min && tp < best.t {
			pos := v_add(ro, v_scale(rd, tp))
			if fabs_d(pos.x) < 28.0 && fabs_d(pos.z) < 28.0 {
				cx := floor_i(pos.x * 1.0)
				cz := floor_i(pos.z * 1.0)
				even := ((cx + cz) & 1) == 0
				col := even ? Vec3{0.82, 0.80, 0.76} : Vec3{0.18, 0.21, 0.26}
				best = HitRecord{
					hit       = true,
					t         = tp,
					pos       = pos,
					outward_n = Vec3{0.0, 1.0, 0.0},
					kind      = .Diffuse,
					albedo    = col,
					ior       = 1.0,
					refl      = even ? 0.20 : 0.10,
					shininess = 20,
				}
			}
		}
	}

	return best
}

is_shadowed :: proc "contextless" (s: ^Scene, origin, light_pos: Vec3, stats: ^TraceStats) -> bool {
	stats.shadow_rays += 1
	to_l := v_sub(light_pos, origin)
	dist := v_len(to_l)
	ldir := v_scale(to_l, 1.0 / dist)
	hit := intersect_scene(s, origin, ldir, RAY_EPS, dist - RAY_EPS)
	if hit.hit {
		stats.shadow_hits += 1
		return true
	}
	return false
}

sky_color :: proc "contextless" (rd: Vec3) -> Vec3 {
	t := clamp_d(0.5 * (rd.y + 1.0), 0.0, 1.0)
	lo := Vec3{0.14, 0.19, 0.30}
	hi := Vec3{0.62, 0.78, 0.96}
	return v_add(v_scale(lo, 1.0 - t), v_scale(hi, t))
}

trace_ray :: proc "contextless" (s: ^Scene, ro, rd: Vec3, depth: int, stats: ^TraceStats) -> Vec3 {
	if depth >= MAX_TRACE_DEPTH {
		return Vec3{0.0, 0.0, 0.0}
	}

	hit := intersect_scene(s, ro, rd, RAY_EPS, 60.0)
	if !hit.hit {
		return sky_color(rd)
	}

	front_face := v_dot(rd, hit.outward_n) < 0.0
	n := front_face ? hit.outward_n : v_scale(hit.outward_n, -1.0)

	if hit.kind == .Dielectric {
		eta := front_face ? (1.0 / hit.ior) : hit.ior
		cos_theta := fmin_d(v_dot(v_scale(rd, -1.0), n), 1.0)
		kr := fresnel_schlick(cos_theta, hit.ior)

		refl_dir := v_norm(v_reflect(rd, n))
		stats.reflect_rays += 1
		refl_col := trace_ray(s, v_add(hit.pos, v_scale(n, RAY_EPS)), refl_dir, depth + 1, stats)

		refr_dir, ok := v_refract(rd, n, eta)
		if !ok {
			stats.tir_events += 1
			return refl_col
		}

		stats.refract_rays += 1
		refr_col := trace_ray(s, v_sub(hit.pos, v_scale(n, RAY_EPS)), v_norm(refr_dir), depth + 1, stats)
		if !front_face {
			// Gentle tint inside glass volume
			refr_col = v_mul(refr_col, hit.albedo)
		}

		return v_add(v_scale(refl_col, kr), v_scale(refr_col, 1.0 - kr))
	}

	// Local Phong illumination with hard shadow rays
	local := v_scale(hit.albedo, 0.14)
	view_dir := v_scale(rd, -1.0)

	for li in 0 ..< s.num_lights {
		l := s.lights[li]
		to_l := v_sub(l.pos, hit.pos)
		ldir := v_norm(to_l)
		ndotl := fmax_d(v_dot(n, ldir), 0.0)
		if ndotl > 0.0 {
			if !is_shadowed(s, v_add(hit.pos, v_scale(n, RAY_EPS)), l.pos, stats) {
				diff := v_scale(v_mul(hit.albedo, l.color), ndotl)
				half_v := v_norm(v_add(ldir, view_dir))
				spec_pow := pow_int_pos(fmax_d(v_dot(n, half_v), 0.0), hit.shininess)
				spec_scale := hit.kind == .Mirror ? 0.55 : 0.28
				spec := v_scale(l.color, spec_pow * spec_scale)
				local = v_add(local, v_add(diff, spec))
			}
		}
	}

	if hit.refl > 0.01 && depth + 1 < MAX_TRACE_DEPTH {
		refl_dir := v_norm(v_reflect(rd, n))
		stats.reflect_rays += 1
		refl_col := trace_ray(s, v_add(hit.pos, v_scale(n, RAY_EPS)), refl_dir, depth + 1, stats)
		if hit.kind == .Mirror {
			refl_col = v_mul(refl_col, hit.albedo)
		}
		local = v_add(v_scale(local, 1.0 - hit.refl), v_scale(refl_col, hit.refl))
	}

	// Subtle distance fog
	fog := clamp_d(hit.t / 34.0, 0.0, 0.85)
	fog = fog * fog
	return v_add(v_scale(local, 1.0 - fog), v_scale(sky_color(rd), fog))
}
