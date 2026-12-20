package main

GBUF_W :: 96
GBUF_H :: 96
GBUF_PIXELS :: GBUF_W * GBUF_H

// Perspective projection parameters (right-handed view space: -Z forward)
NEAR_Z :: f32(0.25)
FAR_Z :: f32(32.0)
TAN_HALF_FOV :: f32(0.577350269) // tan(30 deg) for 60 deg vertical FOV

GBuffer :: struct {
	depth:  [GBUF_PIXELS]f32,  // NDC depth in [0, 1] (1.0 = far sky)
	view_z: [GBUF_PIXELS]f32,  // View-space Z (negative forward)
	normal: [GBUF_PIXELS]Vec3, // View-space unit normal
}

// Convert view-space Z (negative) to [0, 1] depth buffer value
view_z_to_ndc01 :: proc "contextless" (vz: f32) -> f32 {
	z := -vz
	if z <= NEAR_Z do return 0.0
	if z >= FAR_Z do return 1.0
	// Standard perspective depth mapping: (FAR*(z - NEAR)) / (z*(FAR - NEAR))
	return (FAR_Z * (z - NEAR_Z)) / (z * (FAR_Z - NEAR_Z))
}

// Reconstruct view-space 3D position from screen UV [0, 1]^2 and NDC depth [0, 1]
reconstruct_view_pos :: proc "contextless" (u, v, ndc01: f32) -> Vec3 {
	denom := FAR_Z - ndc01 * (FAR_Z - NEAR_Z)
	z_pos := (FAR_Z * NEAR_Z) / max_f32(denom, 1e-5)
	vz := -z_pos
	ndc_x := u * 2.0 - 1.0
	ndc_y := 1.0 - v * 2.0
	vx := ndc_x * TAN_HALF_FOV * z_pos
	vy := ndc_y * TAN_HALF_FOV * z_pos
	return Vec3{vx, vy, vz}
}

// Project view-space position to screen UV [0, 1]^2
project_view_to_uv :: proc "contextless" (p: Vec3) -> (u, v: f32) {
	z_pos := max_f32(-p[2], NEAR_Z)
	inv_tan_z := 1.0 / (TAN_HALF_FOV * z_pos)
	ndc_x := p[0] * inv_tan_z
	ndc_y := p[1] * inv_tan_z
	u = ndc_x * 0.5 + 0.5
	v = 0.5 - ndc_y * 0.5
	return
}

ray_plane_hit :: proc "contextless" (ro, rd, p0, n: Vec3) -> (t: f32, ok: bool) {
	denom := v3_dot(rd, n)
	if abs_f32(denom) < 1e-6 do return 0.0, false
	t = v3_dot(p0 - ro, n) / denom
	if t <= NEAR_Z do return 0.0, false
	return t, true
}

ray_sphere_hit :: proc "contextless" (ro, rd, center: Vec3, radius: f32) -> (t: f32, n: Vec3, ok: bool) {
	oc := ro - center
	b := v3_dot(oc, rd)
	c := v3_dot(oc, oc) - radius * radius
	disc := b * b - c
	if disc < 0.0 do return 0.0, Vec3{}, false
	sq := sqrt_f32(disc)
	t0 := -b - sq
	if t0 > NEAR_Z {
		hit := ro + rd * t0
		return t0, v3_norm(hit - center), true
	}
	t1 := -b + sq
	if t1 > NEAR_Z {
		hit := ro + rd * t1
		return t1, v3_norm(hit - center), true
	}
	return 0.0, Vec3{}, false
}

ray_aabb_hit :: proc "contextless" (ro, rd, bmin, bmax: Vec3) -> (t: f32, n: Vec3, ok: bool) {
	tmin: f32 = NEAR_Z
	tmax: f32 = FAR_Z
	hit_axis: i32 = -1
	hit_sign: f32 = 0.0

	for axis in 0 ..< 3 {
		d := rd[axis]
		if abs_f32(d) < 1e-7 {
			if ro[axis] < bmin[axis] || ro[axis] > bmax[axis] do return 0.0, Vec3{}, false
		} else {
			inv_d := 1.0 / d
			t1 := (bmin[axis] - ro[axis]) * inv_d
			t2 := (bmax[axis] - ro[axis]) * inv_d
			s: f32 = -1.0
			if t1 > t2 {
				tmp := t1
				t1 = t2
				t2 = tmp
				s = 1.0
			}
			if t1 > tmin {
				tmin = t1
				hit_axis = i32(axis)
				hit_sign = s
			}
			if t2 < tmax {
				tmax = t2
			}
			if tmin > tmax do return 0.0, Vec3{}, false
		}
	}

	if hit_axis < 0 do return 0.0, Vec3{}, false
	norm := Vec3{0.0, 0.0, 0.0}
	norm[hit_axis] = hit_sign
	return tmin, norm, true
}

// Synthesize an architectural G-buffer with floor, back wall, stepped boxes, and spheres
// generating rich concave creases, contact shadows, and sharp depth jumps.
render_scene_gbuffer :: proc "contextless" (g: ^GBuffer, yaw_offset: f32) {
	cy := cos_f32(yaw_offset)
	sy := sin_f32(yaw_offset)

	// Transform world-space vector into camera view space (rotated around Y, camera at origin)
	to_view_vec :: proc "contextless" (v: Vec3, c, s: f32) -> Vec3 {
		return Vec3{
			v[0] * c + v[2] * s,
			v[1],
			-v[0] * s + v[2] * c,
		}
	}

	for py in 0 ..< GBUF_H {
		v := (f32(py) + 0.5) / f32(GBUF_H)
		ndc_y := 1.0 - v * 2.0
		for px in 0 ..< GBUF_W {
			u := (f32(px) + 0.5) / f32(GBUF_W)
			ndc_x := u * 2.0 - 1.0

			rd_view := v3_norm(Vec3{ndc_x * TAN_HALF_FOV, ndc_y * TAN_HALF_FOV, -1.0})
			// Rotate ray into world space (inverse Y rotation)
			rd := Vec3{
				rd_view[0] * cy - rd_view[2] * sy,
				rd_view[1],
				rd_view[0] * sy + rd_view[2] * cy,
			}
			ro := Vec3{0.0, 0.15, 0.0}

			best_t: f32 = FAR_Z
			best_n := Vec3{0.0, 0.0, 1.0}

			// 1. Floor plane y = -1.25
			if t, ok := ray_plane_hit(ro, rd, Vec3{0.0, -1.25, 0.0}, Vec3{0.0, 1.0, 0.0}); ok && t < best_t {
				best_t = t
				best_n = Vec3{0.0, 1.0, 0.0}
			}
			// 2. Back wall z = -6.2
			if t, ok := ray_plane_hit(ro, rd, Vec3{0.0, 0.0, -6.2}, Vec3{0.0, 0.0, 1.0}); ok && t < best_t {
				best_t = t
				best_n = Vec3{0.0, 0.0, 1.0}
			}
			// 3. Left stepped box creating a concave corner with floor and back wall
			if t, n, ok := ray_aabb_hit(ro, rd, Vec3{-2.4, -1.25, -6.2}, Vec3{-0.75, 0.55, -4.1}); ok && t < best_t {
				best_t = t
				best_n = n
			}
			// 4. Right foreground pillar creating sharp depth jump against back wall
			if t, n, ok := ray_aabb_hit(ro, rd, Vec3{0.95, -1.25, -4.2}, Vec3{1.95, 1.10, -3.2}); ok && t < best_t {
				best_t = t
				best_n = n
			}
			// 5. Center low plinth box
			if t, n, ok := ray_aabb_hit(ro, rd, Vec3{-0.65, -1.25, -5.0}, Vec3{0.65, -0.55, -3.8}); ok && t < best_t {
				best_t = t
				best_n = n
			}
			// 6. Sphere resting on plinth (contact crease)
			if t, n, ok := ray_sphere_hit(ro, rd, Vec3{0.0, 0.05, -4.4}, 0.60); ok && t < best_t {
				best_t = t
				best_n = n
			}
			// 7. Second smaller sphere nestled in floor-wall-plinth corner
			if t, n, ok := ray_sphere_hit(ro, rd, Vec3{-0.95, -0.82, -3.65}, 0.43); ok && t < best_t {
				best_t = t
				best_n = n
			}

			hit_world := ro + rd * best_t
			hit_view := to_view_vec(hit_world - ro, cy, sy)
			n_view := v3_norm(to_view_vec(best_n, cy, sy))

			idx := py * GBUF_W + px
			g.view_z[idx] = hit_view[2]
			g.depth[idx] = view_z_to_ndc01(hit_view[2])
			g.normal[idx] = n_view
		}
	}
}
