package main

import "math"

type Triangle struct {
	V      [3]Vec3
	Normal Vec3
	Color  Vec3
}

const MaxTris = 256

type SceneMesh struct {
	Tris    [MaxTris]Triangle
	NumTris int
}

func addTri(m *SceneMesh, a, b, c, col Vec3) {
	if m.NumTris >= MaxTris {
		return
	}
	n := v3Norm(v3Cross(v3Sub(b, a), v3Sub(c, a)))
	m.Tris[m.NumTris] = Triangle{
		V:      [3]Vec3{a, b, c},
		Normal: n,
		Color:  col,
	}
	m.NumTris++
}

func addQuad(m *SceneMesh, a, b, c, d, col Vec3) {
	addTri(m, a, b, c, col)
	addTri(m, a, c, d, col)
}

func rotYVec(p Vec3, ang float32) Vec3 {
	c := float32(math.Cos(float64(ang)))
	s := float32(math.Sin(float64(ang)))
	return Vec3{c*p.X + s*p.Z, p.Y, -s*p.X + c*p.Z}
}

func addBox(m *SceneMesh, center, half Vec3, yaw float32, col Vec3) {
	corners := [8]Vec3{
		{-half.X, -half.Y, -half.Z},
		{half.X, -half.Y, -half.Z},
		{half.X, half.Y, -half.Z},
		{-half.X, half.Y, -half.Z},
		{-half.X, -half.Y, half.Z},
		{half.X, -half.Y, half.Z},
		{half.X, half.Y, half.Z},
		{-half.X, half.Y, half.Z},
	}
	for i := 0; i < 8; i++ {
		corners[i] = v3Add(rotYVec(corners[i], yaw), center)
	}
	// Front (-Z), Back (+Z), Left (-X), Right (+X), Top (+Y), Bottom (-Y)
	addQuad(m, corners[0], corners[3], corners[2], corners[1], col)
	addQuad(m, corners[5], corners[6], corners[7], corners[4], col)
	addQuad(m, corners[4], corners[7], corners[3], corners[0], col)
	addQuad(m, corners[1], corners[2], corners[6], corners[5], col)
	addQuad(m, corners[3], corners[7], corners[6], corners[2], col)
	addQuad(m, corners[4], corners[0], corners[1], corners[5], col)
}

func addOctahedron(m *SceneMesh, center Vec3, r float32, yaw float32, col Vec3) {
	top := v3Add(center, Vec3{0, r, 0})
	bot := v3Add(center, Vec3{0, -r, 0})
	ring := [4]Vec3{
		{r, 0, 0},
		{0, 0, r},
		{-r, 0, 0},
		{0, 0, -r},
	}
	for i := 0; i < 4; i++ {
		ring[i] = v3Add(center, rotYVec(ring[i], yaw))
	}
	for i := 0; i < 4; i++ {
		j := (i + 1) & 3
		addTri(m, ring[i], top, ring[j], col)
		addTri(m, ring[j], bot, ring[i], col)
	}
}

func buildShadowScene(m *SceneMesh) {
	m.NumTris = 0

	// 4x4 checkerboard tiled ground floor at y = -1.0
	const gridN = 4
	const tileSize float32 = 2.4
	start := -float32(gridN) * tileSize * 0.5
	for gz := 0; gz < gridN; gz++ {
		for gx := 0; gx < gridN; gx++ {
			x0 := start + float32(gx)*tileSize
			x1 := x0 + tileSize
			z0 := start + float32(gz)*tileSize
			z1 := z0 + tileSize
			col := Vec3{0.78, 0.76, 0.71}
			if ((gx + gz) & 1) == 1 {
				col = Vec3{0.46, 0.50, 0.56}
			}
			addQuad(m,
				Vec3{x0, -1.0, z0},
				Vec3{x0, -1.0, z1},
				Vec3{x1, -1.0, z1},
				Vec3{x1, -1.0, z0},
				col,
			)
		}
	}

	// Stepped central altar pedestal
	addBox(m, Vec3{0.0, -0.78, 0.0}, Vec3{1.45, 0.22, 1.45}, 0.15, Vec3{0.62, 0.60, 0.58})
	addBox(m, Vec3{0.0, -0.35, 0.0}, Vec3{0.78, 0.21, 0.78}, 0.42, Vec3{0.82, 0.46, 0.24})

	// Floating rotated octahedron above pedestal
	addOctahedron(m, Vec3{0.0, 0.68, 0.0}, 0.62, 0.55, Vec3{0.92, 0.76, 0.24})

	// Three surrounding tall pillars + lintel beam casting dramatic shadows
	addBox(m, Vec3{-2.1, 0.2, 0.9}, Vec3{0.34, 1.2, 0.34}, 0.12, Vec3{0.30, 0.58, 0.76})
	addBox(m, Vec3{2.0, 0.1, 1.1}, Vec3{0.34, 1.1, 0.34}, -0.18, Vec3{0.30, 0.58, 0.76})
	addBox(m, Vec3{-0.2, 0.45, 2.3}, Vec3{0.42, 1.45, 0.42}, 0.25, Vec3{0.66, 0.34, 0.44})
	addBox(m, Vec3{0.0, 1.55, 1.0}, Vec3{2.25, 0.18, 0.32}, 0.08, Vec3{0.72, 0.68, 0.60})

	// Foreground block
	addBox(m, Vec3{-1.45, -0.55, -1.45}, Vec3{0.45, 0.45, 0.45}, 0.65, Vec3{0.42, 0.74, 0.48})
}
