package main

MAX_BRUSH_PLANES :: 18
MAX_BRUSHES :: 48

Plane :: struct {
	n: Vec3,
	d: f64, // dot(n, p) <= d inside brush
}

ConvexBrush :: struct {
	num_planes: int,
	planes:     [MAX_BRUSH_PLANES]Plane,
	bmin:       Vec3,
	bmax:       Vec3,
}

CollisionWorld :: struct {
	num_brushes: int,
	brushes:     [MAX_BRUSHES]ConvexBrush,
}

SweepTrace :: struct {
	hit:          bool,
	start_solid:  bool,
	all_solid:    bool,
	fraction:     f64,
	normal:       Vec3,
	end_pos:      Vec3,
}

world_reset :: proc "contextless" (w: ^CollisionWorld) {
	w.num_brushes = 0
}

brush_add_plane :: proc "contextless" (b: ^ConvexBrush, n: Vec3, point_on_plane: Vec3) {
	if b.num_planes >= MAX_BRUSH_PLANES do return
	un := v_norm(n)
	b.planes[b.num_planes] = Plane{n = un, d = v_dot(un, point_on_plane)}
	b.num_planes += 1
}

world_add_box :: proc "contextless" (w: ^CollisionWorld, bmin, bmax: Vec3) {
	if w.num_brushes >= MAX_BRUSHES do return
	b := &w.brushes[w.num_brushes]
	b.num_planes = 0
	b.bmin = bmin
	b.bmax = bmax

	// 6 axial planes
	brush_add_plane(b, Vec3{-1, 0, 0}, bmin)
	brush_add_plane(b, Vec3{ 1, 0, 0}, bmax)
	brush_add_plane(b, Vec3{ 0,-1, 0}, bmin)
	brush_add_plane(b, Vec3{ 0, 1, 0}, bmax)
	brush_add_plane(b, Vec3{ 0, 0,-1}, bmin)
	brush_add_plane(b, Vec3{ 0, 0, 1}, bmax)
	w.num_brushes += 1
}

// Adds a sloped ramp ascending along +X from (x0, y_base) to (x1, y_top), spanning [z0, z1].
// Includes axial and 45-deg edge bevel planes to keep capsule sweeps smooth at ramp edges.
world_add_ramp_x :: proc "contextless" (w: ^CollisionWorld, x0, x1, y_base, y_top, z0, z1: f64) {
	if w.num_brushes >= MAX_BRUSHES do return
	b := &w.brushes[w.num_brushes]
	b.num_planes = 0
	b.bmin = Vec3{x0, y_base, z0}
	b.bmax = Vec3{x1, y_top, z1}

	dx := x1 - x0
	dy := y_top - y_base
	// Bounding planes
	brush_add_plane(b, Vec3{ 0,-1, 0}, Vec3{x0, y_base, z0})
	brush_add_plane(b, Vec3{ 1, 0, 0}, Vec3{x1, y_top, z0})
	brush_add_plane(b, Vec3{-1, 0, 0}, Vec3{x0, y_base, z0})
	brush_add_plane(b, Vec3{ 0, 0,-1}, Vec3{x0, y_base, z0})
	brush_add_plane(b, Vec3{ 0, 0, 1}, Vec3{x1, y_top, z1})
	brush_add_plane(b, Vec3{ 0, 1, 0}, Vec3{x1, y_top, z1})
	// Sloped face normal: (-dy, dx, 0)
	brush_add_plane(b, Vec3{-dy, dx, 0.0}, Vec3{x0, y_base, z0})

	// Bevel plane at top edge (x1, y_top)
	brush_add_plane(b, Vec3{ 1, 1, 0}, Vec3{x1, y_top, z0})
	w.num_brushes += 1
}

// Adds an oriented vertical wall segment from p0(x0, z0) to p1(x1, z1) with half_thick and bevel end-caps.
world_add_angled_wall :: proc "contextless" (w: ^CollisionWorld, x0, z0, x1, z1, half_thick, y_min, y_max: f64) {
	if w.num_brushes >= MAX_BRUSHES do return
	b := &w.brushes[w.num_brushes]
	b.num_planes = 0

	dir := v_norm(Vec3{x1 - x0, 0.0, z1 - z0})
	perp := Vec3{-dir.z, 0.0, dir.x}

	p0 := Vec3{x0, y_min, z0}
	p1 := Vec3{x1, y_max, z1}

	pad := half_thick + 0.05
	b.bmin = Vec3{min_f64(x0, x1) - pad, y_min, min_f64(z0, z1) - pad}
	b.bmax = Vec3{max_f64(x0, x1) + pad, y_max, max_f64(z0, z1) + pad}

	// Top / bottom
	brush_add_plane(b, Vec3{0, -1, 0}, Vec3{x0, y_min, z0})
	brush_add_plane(b, Vec3{0,  1, 0}, Vec3{x1, y_max, z1})
	// Side faces
	brush_add_plane(b, perp, v_add(p0, v_scale(perp, half_thick)))
	brush_add_plane(b, v_scale(perp, -1.0), v_sub(p0, v_scale(perp, half_thick)))
	// End caps
	brush_add_plane(b, dir, v_add(p1, v_scale(dir, half_thick)))
	brush_add_plane(b, v_scale(dir, -1.0), v_sub(p0, v_scale(dir, half_thick)))
	// 45-deg bevel planes on the 4 vertical corners of the wall to prevent acute snagging
	bevel0 := v_norm(v_add(dir, perp))
	bevel1 := v_norm(v_sub(dir, perp))
	bevel2 := v_norm(v_sub(perp, dir))
	bevel3 := v_norm(v_scale(v_add(dir, perp), -1.0))
	c0 := v_add(v_add(p1, v_scale(dir, half_thick)), v_scale(perp, half_thick))
	c1 := v_sub(v_add(p1, v_scale(dir, half_thick)), v_scale(perp, half_thick))
	c2 := v_add(v_sub(p0, v_scale(dir, half_thick)), v_scale(perp, half_thick))
	c3 := v_sub(v_sub(p0, v_scale(dir, half_thick)), v_scale(perp, half_thick))
	brush_add_plane(b, bevel0, c0)
	brush_add_plane(b, bevel1, c1)
	brush_add_plane(b, bevel2, c2)
	brush_add_plane(b, bevel3, c3)
	// Axial bounding bevels (Quake style)
	brush_add_plane(b, Vec3{-1, 0, 0}, b.bmin)
	brush_add_plane(b, Vec3{ 1, 0, 0}, b.bmax)
	brush_add_plane(b, Vec3{ 0, 0,-1}, b.bmin)
	brush_add_plane(b, Vec3{ 0, 0, 1}, b.bmax)

	w.num_brushes += 1
}

CAPSULE_SKIN :: 0.001

sweep_capsule_brush :: proc "contextless" (
	start, end: Vec3,
	radius, half_seg: f64,
	b: ^ConvexBrush,
) -> SweepTrace {
	tr := SweepTrace{fraction = 1.0, end_pos = end}

	// Quick swept AABB rejection
	pad_xz := radius + 0.02
	pad_y := radius + half_seg + 0.02
	smin_x := min_f64(start.x, end.x) - pad_xz
	smax_x := max_f64(start.x, end.x) + pad_xz
	smin_y := min_f64(start.y, end.y) - pad_y
	smax_y := max_f64(start.y, end.y) + pad_y
	smin_z := min_f64(start.z, end.z) - pad_xz
	smax_z := max_f64(start.z, end.z) + pad_xz

	if smax_x < b.bmin.x || smin_x > b.bmax.x ||
	   smax_y < b.bmin.y || smin_y > b.bmax.y ||
	   smax_z < b.bmin.z || smin_z > b.bmax.z {
		return tr
	}

	enter_frac: f64 = -1.0
	leave_frac: f64 = 1.0
	hit_normal := Vec3{0, 1, 0}
	starts_out := false
	ends_out := false

	for i := 0; i < b.num_planes; i += 1 {
		pl := b.planes[i]
		// Minkowski expansion of plane for vertical capsule: radius + half_seg * |n.y|
		d_exp := pl.d + radius + half_seg * abs_f64(pl.n.y)
		d1 := v_dot(start, pl.n) - d_exp
		d2 := v_dot(end, pl.n) - d_exp

		if d1 > 0.0 do starts_out = true
		if d2 > 0.0 do ends_out = true

		// Completely outside this plane -> no intersection
		if d1 > 0.0 && d2 >= d1 {
			return tr
		}
		if d1 <= 0.0 && d2 <= 0.0 {
			continue
		}

		if d1 > d2 {
			// Entering brush
			f := (d1 - CAPSULE_SKIN) / (d1 - d2)
			if f < 0.0 do f = 0.0
			if f > enter_frac {
				enter_frac = f
				hit_normal = pl.n
			}
		} else {
			// Leaving brush
			f := (d1 + CAPSULE_SKIN) / (d1 - d2)
			if f > 1.0 do f = 1.0
			if f < leave_frac {
				leave_frac = f
			}
		}
	}

	if !starts_out {
		tr.start_solid = true
		if !ends_out do tr.all_solid = true
		tr.fraction = 0.0
		tr.end_pos = start
		return tr
	}

	if enter_frac < leave_frac && enter_frac >= -1.0 && enter_frac < 1.0 {
		if enter_frac < 0.0 do enter_frac = 0.0
		tr.hit = true
		tr.fraction = enter_frac
		tr.normal = hit_normal
		tr.end_pos = v_add(start, v_scale(v_sub(end, start), enter_frac))
	}
	return tr
}

world_sweep_capsule :: proc "contextless" (
	w: ^CollisionWorld,
	start, end: Vec3,
	radius, half_seg: f64,
) -> SweepTrace {
	best := SweepTrace{fraction = 1.0, end_pos = end}
	for i := 0; i < w.num_brushes; i += 1 {
		tr := sweep_capsule_brush(start, end, radius, half_seg, &w.brushes[i])
		if tr.start_solid {
			best.start_solid = true
			if tr.all_solid do best.all_solid = true
			best.fraction = 0.0
			best.end_pos = start
			return best
		}
		if tr.hit && tr.fraction < best.fraction {
			best = tr
		}
	}
	return best
}
