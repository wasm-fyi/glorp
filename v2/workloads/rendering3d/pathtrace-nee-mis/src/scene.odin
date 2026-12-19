package main

MAX_PRIMS :: 192
MAX_MATS :: 16
MAX_LIGHTS :: 8

PRIM_TRIANGLE :: 0
PRIM_SPHERE :: 1

MAT_LAMBERTIAN :: 0
MAT_GGX_CONDUCTOR :: 1
MAT_COATED_PLASTIC :: 2
MAT_EMISSIVE :: 3

Material :: struct {
	kind:       i32,
	albedo:     Vec3,
	f0:         Vec3,   // Specular base reflectance for GGX conductor / plastic
	emission:   Vec3,
	roughness:  f32,    // Linear roughness [0.04, 1.0]
	spec_prob:  f32,    // Lobe sampling probability for coated plastic
}

Primitive :: struct {
	kind:    i32,
	mat_id:  i32,
	light_id: i32, // >= 0 if this primitive belongs to an area light
	// Triangle: v0, e1 = v1-v0, e2 = v2-v0, n = geometric normal
	// Sphere:   v0 = center, radius in e1[0]
	v0: Vec3,
	e1: Vec3,
	e2: Vec3,
	n:  Vec3,
}

AreaLight :: struct {
	origin:   Vec3,
	edge_u:   Vec3,
	edge_v:   Vec3,
	normal:   Vec3,
	radiance: Vec3,
	area:     f32,
	pmf:      f32,
	cdf_hi:   f32,
}

Scene :: struct {
	mats:        [MAX_MATS]Material,
	mat_count:   i32,
	prims:       [MAX_PRIMS]Primitive,
	prim_count:  i32,
	lights:      [MAX_LIGHTS]AreaLight,
	light_count: i32,
}

scene_reset :: proc "contextless" (s: ^Scene) {
	s.mat_count = 0
	s.prim_count = 0
	s.light_count = 0
}

scene_add_mat :: proc "contextless" (s: ^Scene, m: Material) -> i32 {
	id := s.mat_count
	s.mats[id] = m
	s.mat_count += 1
	return id
}

scene_add_tri :: proc "contextless" (s: ^Scene, v0, v1, v2: Vec3, mat_id: i32, light_id: i32 = -1) {
	if s.prim_count >= MAX_PRIMS do return
	e1 := v1 - v0
	e2 := v2 - v0
	n := v3_norm(v3_cross(e1, e2))
	s.prims[s.prim_count] = Primitive{
		kind = PRIM_TRIANGLE,
		mat_id = mat_id,
		light_id = light_id,
		v0 = v0,
		e1 = e1,
		e2 = e2,
		n = n,
	}
	s.prim_count += 1
}

scene_add_quad :: proc "contextless" (s: ^Scene, origin, u, v: Vec3, mat_id: i32, light_id: i32 = -1) {
	p0 := origin
	p1 := origin + u
	p2 := origin + u + v
	p3 := origin + v
	scene_add_tri(s, p0, p1, p2, mat_id, light_id)
	scene_add_tri(s, p0, p2, p3, mat_id, light_id)
}

scene_add_sphere :: proc "contextless" (s: ^Scene, center: Vec3, radius: f32, mat_id: i32) {
	if s.prim_count >= MAX_PRIMS do return
	s.prims[s.prim_count] = Primitive{
		kind = PRIM_SPHERE,
		mat_id = mat_id,
		light_id = -1,
		v0 = center,
		e1 = Vec3{radius, radius * radius, 0},
		e2 = Vec3{0, 0, 0},
		n = Vec3{0, 1, 0},
	}
	s.prim_count += 1
}

scene_add_area_light :: proc "contextless" (s: ^Scene, origin, u, v, radiance: Vec3) -> i32 {
	if s.light_count >= MAX_LIGHTS do return -1
	mat_id := scene_add_mat(s, Material{
		kind = MAT_EMISSIVE,
		emission = radiance,
	})
	lid := s.light_count
	cr := v3_cross(u, v)
	area := v3_len(cr)
	n := cr * (1.0 / max_f32(area, 1e-8))
	s.lights[lid] = AreaLight{
		origin = origin,
		edge_u = u,
		edge_v = v,
		normal = n,
		radiance = radiance,
		area = area,
	}
	s.light_count += 1
	scene_add_quad(s, origin, u, v, mat_id, lid)
	return lid
}

// Add a Y-rotated 3D box (12 triangles)
scene_add_box :: proc "contextless" (s: ^Scene, center, half_ext: Vec3, yaw: f32, mat_id: i32) {
	cy := cos_f32(yaw)
	sy := sin_f32(yaw)
	xform :: #force_inline proc "contextless" (c, h: Vec3, cy, sy, sx, sy_f, sz: f32) -> Vec3 {
		lx := sx * h[0]
		ly := sy_f * h[1]
		lz := sz * h[2]
		return Vec3{
			c[0] + cy * lx + sy * lz,
			c[1] + ly,
			c[2] - sy * lx + cy * lz,
		}
	}
	v: [8]Vec3
	v[0] = xform(center, half_ext, cy, sy, -1, -1, -1)
	v[1] = xform(center, half_ext, cy, sy,  1, -1, -1)
	v[2] = xform(center, half_ext, cy, sy,  1,  1, -1)
	v[3] = xform(center, half_ext, cy, sy, -1,  1, -1)
	v[4] = xform(center, half_ext, cy, sy, -1, -1,  1)
	v[5] = xform(center, half_ext, cy, sy,  1, -1,  1)
	v[6] = xform(center, half_ext, cy, sy,  1,  1,  1)
	v[7] = xform(center, half_ext, cy, sy, -1,  1,  1)

	// 6 faces (outward CCW)
	scene_add_tri(s, v[4], v[5], v[6], mat_id); scene_add_tri(s, v[4], v[6], v[7], mat_id) // +Z
	scene_add_tri(s, v[1], v[0], v[3], mat_id); scene_add_tri(s, v[1], v[3], v[2], mat_id) // -Z
	scene_add_tri(s, v[5], v[1], v[2], mat_id); scene_add_tri(s, v[5], v[2], v[6], mat_id) // +X
	scene_add_tri(s, v[0], v[4], v[7], mat_id); scene_add_tri(s, v[0], v[7], v[3], mat_id) // -X
	scene_add_tri(s, v[7], v[6], v[2], mat_id); scene_add_tri(s, v[7], v[2], v[3], mat_id) // +Y
	scene_add_tri(s, v[0], v[1], v[5], mat_id); scene_add_tri(s, v[0], v[5], v[4], mat_id) // -Y
}

// Add a faceted 8-triangle octahedron jewel
scene_add_octahedron :: proc "contextless" (s: ^Scene, center: Vec3, radius: f32, mat_id: i32) {
	top := center + Vec3{0, radius * 1.25, 0}
	bot := center + Vec3{0, -radius * 1.25, 0}
	px := center + Vec3{radius, 0, 0}
	nx := center + Vec3{-radius, 0, 0}
	pz := center + Vec3{0, 0, radius}
	nz := center + Vec3{0, 0, -radius}

	scene_add_tri(s, top, pz, px, mat_id)
	scene_add_tri(s, top, px, nz, mat_id)
	scene_add_tri(s, top, nz, nx, mat_id)
	scene_add_tri(s, top, nx, pz, mat_id)
	scene_add_tri(s, bot, px, pz, mat_id)
	scene_add_tri(s, bot, nz, px, mat_id)
	scene_add_tri(s, bot, nx, nz, mat_id)
	scene_add_tri(s, bot, pz, nx, mat_id)
}

scene_finalize_lights :: proc "contextless" (s: ^Scene) {
	total_power: f32 = 0.0
	powers: [MAX_LIGHTS]f32
	for i: i32 = 0; i < s.light_count; i += 1 {
		rad := s.lights[i].radiance
		lum := 0.2126 * rad[0] + 0.7152 * rad[1] + 0.0722 * rad[2]
		p := lum * s.lights[i].area
		powers[i] = p
		total_power += p
	}
	acc: f32 = 0.0
	inv_total := total_power > 1e-8 ? (1.0 / total_power) : 1.0
	for i: i32 = 0; i < s.light_count; i += 1 {
		pmf := powers[i] * inv_total
		acc += pmf
		s.lights[i].pmf = pmf
		s.lights[i].cdf_hi = (i == s.light_count - 1) ? 1.0 : acc
	}
}

// Build complete Cornell Box + glossy conductors + coated plastic + dual area lights
scene_build_cornell_mis :: proc "contextless" (s: ^Scene) {
	scene_reset(s)

	m_white := scene_add_mat(s, Material{
		kind = MAT_LAMBERTIAN, albedo = Vec3{0.73, 0.73, 0.73},
	})
	m_red := scene_add_mat(s, Material{
		kind = MAT_LAMBERTIAN, albedo = Vec3{0.65, 0.07, 0.06},
	})
	m_green := scene_add_mat(s, Material{
		kind = MAT_LAMBERTIAN, albedo = Vec3{0.12, 0.48, 0.15},
	})
	m_floor := scene_add_mat(s, Material{
		kind = MAT_COATED_PLASTIC,
		albedo = Vec3{0.58, 0.56, 0.52},
		f0 = Vec3{0.05, 0.05, 0.05},
		roughness = 0.24,
		spec_prob = 0.35,
	})
	m_gold := scene_add_mat(s, Material{
		kind = MAT_GGX_CONDUCTOR,
		f0 = Vec3{0.96, 0.76, 0.32},
		roughness = 0.14,
	})
	m_copper := scene_add_mat(s, Material{
		kind = MAT_GGX_CONDUCTOR,
		f0 = Vec3{0.94, 0.54, 0.38},
		roughness = 0.18,
	})
	m_silver := scene_add_mat(s, Material{
		kind = MAT_GGX_CONDUCTOR,
		f0 = Vec3{0.90, 0.92, 0.95},
		roughness = 0.09,
	})
	m_blue_plastic := scene_add_mat(s, Material{
		kind = MAT_COATED_PLASTIC,
		albedo = Vec3{0.12, 0.28, 0.68},
		f0 = Vec3{0.06, 0.06, 0.06},
		roughness = 0.12,
		spec_prob = 0.45,
	})

	// Cornell Box room spanning x in [-2, 2], y in [0, 4], z in [-2, 2]
	// Floor (y = 0, normal +Y)
	scene_add_quad(s, Vec3{-2, 0, -2}, Vec3{0, 0, 4}, Vec3{4, 0, 0}, m_floor)
	// Ceiling (y = 4, normal -Y)
	scene_add_quad(s, Vec3{-2, 4, -2}, Vec3{4, 0, 0}, Vec3{0, 0, 4}, m_white)
	// Back wall (z = -2, normal +Z)
	scene_add_quad(s, Vec3{-2, 0, -2}, Vec3{4, 0, 0}, Vec3{0, 4, 0}, m_white)
	// Left wall (x = -2, normal +X, red)
	scene_add_quad(s, Vec3{-2, 0,  2}, Vec3{0, 0, -4}, Vec3{0, 4, 0}, m_red)
	// Right wall (x = +2, normal -X, green)
	scene_add_quad(s, Vec3{ 2, 0, -2}, Vec3{0, 0,  4}, Vec3{0, 4, 0}, m_green)

	// Dual Area Lights for rich NEE + MIS balancing (large softbox + small bright accent)
	// Overhead softbox (normal -Y)
	_ = scene_add_area_light(s, Vec3{-0.75, 3.98, -0.75}, Vec3{1.5, 0, 0}, Vec3{0, 0, 1.5}, Vec3{14.0, 12.5, 10.5})
	// Small intense cyan-white side accent strip on upper right wall (normal -X)
	_ = scene_add_area_light(s, Vec3{1.97, 2.55, -0.55}, Vec3{0, 0, 0.9}, Vec3{0, 0.45, 0}, Vec3{18.0, 22.0, 26.0})

	// Interior scene geometry: boxes, faceted gold jewel, GGX metallic & coated spheres
	scene_add_box(s, Vec3{-0.85, 0.95, -0.75}, Vec3{0.55, 0.95, 0.55}, 0.34, m_silver)
	scene_add_box(s, Vec3{ 0.78, 0.48,  0.42}, Vec3{0.58, 0.48, 0.58}, -0.42, m_white)
	scene_add_octahedron(s, Vec3{0.78, 1.48, 0.42}, 0.42, m_gold)
	scene_add_sphere(s, Vec3{-0.75, 0.55, 0.75}, 0.55, m_copper)
	scene_add_sphere(s, Vec3{ 0.15, 0.46, -0.85}, 0.46, m_blue_plastic)
	scene_add_sphere(s, Vec3{-0.85, 2.32, -0.75}, 0.42, m_gold)

	scene_finalize_lights(s)
}
