package main

Vec2 :: struct {
	x: f64,
	y: f64,
}

vec2_angle :: proc "contextless" (ux, uy, vx, vy: f64) -> f64 {
	dot := ux * vx + uy * vy
	len_u := m_sqrt(ux * ux + uy * uy)
	len_v := m_sqrt(vx * vx + vy * vy)
	denom := len_u * len_v
	if denom < 1e-12 do return 0.0
	ang := m_acos(m_clamp(dot / denom, -1.0, 1.0))
	if ux * vy - uy * vx < 0.0 {
		return -ang
	}
	return ang
}

// W3C SVG 1.1 Appendix F.6.5 & F.6.6:
// Convert SVG elliptical arc (x1, y1, rx, ry, phi_deg, large_arc, sweep, x2, y2)
// into up to 4 exact cubic Bezier segments (splitting at <= 90 degrees).
arc_to_cubics :: proc "contextless" (
	p: ^PathResult,
	x1, y1, rx_in, ry_in, phi_deg: f64,
	large_arc, sweep: bool,
	x2, y2: f64,
) {
	if m_abs(x1 - x2) < 1e-9 && m_abs(y1 - y2) < 1e-9 {
		return
	}

	rx := m_abs(rx_in)
	ry := m_abs(ry_in)
	if rx < 1e-9 || ry < 1e-9 {
		path_push_line(p, x1, y1, x2, y2)
		return
	}

	phi := phi_deg * (PI / 180.0)
	cos_phi := m_cos(phi)
	sin_phi := m_sin(phi)

	// Step 1: Compute (x1', y1')
	dx2 := 0.5 * (x1 - x2)
	dy2 := 0.5 * (y1 - y2)
	x1p := cos_phi * dx2 + sin_phi * dy2
	y1p := -sin_phi * dx2 + cos_phi * dy2

	// Step 2: Ensure radii are large enough
	rx2 := rx * rx
	ry2 := ry * ry
	x1p2 := x1p * x1p
	y1p2 := y1p * y1p

	lambda := x1p2 / rx2 + y1p2 / ry2
	if lambda > 1.0 {
		s := m_sqrt(lambda)
		rx *= s
		ry *= s
		rx2 = rx * rx
		ry2 = ry * ry
	}

	// Step 3: Compute center (cx', cy')
	num := rx2 * ry2 - rx2 * y1p2 - ry2 * x1p2
	den := rx2 * y1p2 + ry2 * x1p2
	coef: f64 = 0.0
	if den > 1e-18 && num > 0.0 {
		coef = m_sqrt(num / den)
	}
	if large_arc == sweep {
		coef = -coef
	}

	cxp := coef * (rx * y1p) / ry
	cyp := coef * -(ry * x1p) / rx

	// Step 4: Transform center back to (cx, cy)
	mx := 0.5 * (x1 + x2)
	my := 0.5 * (y1 + y2)
	cx := cos_phi * cxp - sin_phi * cyp + mx
	cy := sin_phi * cxp + cos_phi * cyp + my

	// Step 5: Compute theta1 and dtheta
	vx := (x1p - cxp) / rx
	vy := (y1p - cyp) / ry
	nx := (-x1p - cxp) / rx
	ny := (-y1p - cyp) / ry

	theta1 := vec2_angle(1.0, 0.0, vx, vy)
	dtheta := vec2_angle(vx, vy, nx, ny)

	if !sweep && dtheta > 0.0 {
		dtheta -= TWO_PI
	} else if sweep && dtheta < 0.0 {
		dtheta += TWO_PI
	}

	// Split arc into <= 90-degree pieces and convert each to cubic Bezier
	n_segs := m_ceil_i32(m_abs(dtheta) / HALF_PI)
	if n_segs < 1 do n_segs = 1
	if n_segs > 8 do n_segs = 8

	dt := dtheta / f64(n_segs)
	alpha := (4.0 / 3.0) * m_tan(0.25 * dt)

	cur_x := x1
	cur_y := y1
	for i := i32(0); i < n_segs; i += 1 {
		t1 := theta1 + f64(i) * dt
		t2 := theta1 + f64(i + 1) * dt

		c1 := m_cos(t1)
		s1 := m_sin(t1)
		c2 := m_cos(t2)
		s2 := m_sin(t2)

		// Unit circle cubic control points
		ep1x := c1 - alpha * s1
		ep1y := s1 + alpha * c1
		ep2x := c2 + alpha * s2
		ep2y := s2 - alpha * c2

		// Scale by (rx, ry), rotate by phi, translate by (cx, cy)
		cp1x := cx + cos_phi * (rx * ep1x) - sin_phi * (ry * ep1y)
		cp1y := cy + sin_phi * (rx * ep1x) + cos_phi * (ry * ep1y)
		cp2x := cx + cos_phi * (rx * ep2x) - sin_phi * (ry * ep2y)
		cp2y := cy + sin_phi * (rx * ep2x) + cos_phi * (ry * ep2y)

		ex := i == n_segs - 1 ? x2 : (cx + cos_phi * (rx * c2) - sin_phi * (ry * s2))
		ey := i == n_segs - 1 ? y2 : (cy + sin_phi * (rx * c2) + cos_phi * (ry * s2))

		path_push_cubic(p, cur_x, cur_y, cp1x, cp1y, cp2x, cp2y, ex, ey)
		cur_x = ex
		cur_y = ey
	}
}
