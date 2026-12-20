package main

import "math"

var gClipper Clipper

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func fnv1a64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

func verifyKATs() bool {
	gClipper.Planes = DefaultClipFrustum()

	// 1. Oversized square [-2, 2]^2 clipped to [-1, 1]^2
	sq := []Vertex{
		{X: -2, Y: -2, Z: 0, W: 1, U: 0, V: 0},
		{X: 2, Y: -2, Z: 0, W: 1, U: 1, V: 0},
		{X: 2, Y: 2, Z: 0, W: 1, U: 1, V: 1},
		{X: -2, Y: 2, Z: 0, W: 1, U: 0, V: 1},
	}
	clipped := gClipper.ClipPolygon(sq)
	if len(clipped) != 4 {
		return false
	}
	if math.Abs(ComputeNDCArea(clipped)-4.0) > 1e-9 {
		return false
	}

	// 2. Rotated diamond crossing 4 frustum edges -> exact octagon, area 3.5
	diamond := []Vertex{
		{X: 0, Y: 1.5, Z: 0, W: 1},
		{X: -1.5, Y: 0, Z: 0, W: 1},
		{X: 0, Y: -1.5, Z: 0, W: 1},
		{X: 1.5, Y: 0, Z: 0, W: 1},
	}
	clipped = gClipper.ClipPolygon(diamond)
	if len(clipped) != 8 {
		return false
	}
	if math.Abs(ComputeNDCArea(clipped)-3.5) > 1e-9 {
		return false
	}

	// 3. Completely outside polygon
	outside := []Vertex{
		{X: 1.2, Y: 1.2, Z: 0, W: 1},
		{X: 2.0, Y: 1.2, Z: 0, W: 1},
		{X: 1.6, Y: 2.0, Z: 0, W: 1},
	}
	if len(gClipper.ClipPolygon(outside)) != 0 {
		return false
	}

	// 4. Perspective near-plane clipping check (z + w >= 0)
	nearTri := []Vertex{
		{X: -0.5, Y: -0.5, Z: -1.5, W: 0.5, U: 0.0, V: 0.0},
		{X: 0.5, Y: -0.5, Z: 0.0, W: 2.0, U: 1.0, V: 0.0},
		{X: 0.0, Y: 0.5, Z: 0.0, W: 2.0, U: 0.5, V: 1.0},
	}
	clipped = gClipper.ClipPolygon(nearTri)
	if len(clipped) != 4 {
		return false
	}
	for _, v := range clipped {
		for _, p := range gClipper.Planes {
			if p.Eval(v) < -1e-9 {
				return false
			}
		}
	}

	return true
}

//go:wasmexport benchmark
func benchmark() uint64 {
	if !verifyKATs() {
		return 0xDEAD0001
	}

	gClipper.Planes = DefaultClipFrustum()
	proj := MakePerspective(1.1, 4.0/3.0, 0.5, 40.0)

	var rng uint64 = 0x20261218CAFEBABE
	var checksum uint64 = 14695981039346656037
	var polyBuf [10]Vertex

	totalClippedPolys := uint64(0)
	totalClippedVerts := uint64(0)

	for i := 0; i < 1500; i++ {
		nSides := 3 + int(splitmix64(&rng)%6) // 3..8-gon convex polygon
		radius := 0.4 + float64(splitmix64(&rng)%2000)*0.0015
		tx := (float64(int64(splitmix64(&rng)%4001)-2000) / 1000.0) * 3.5
		ty := (float64(int64(splitmix64(&rng)%4001)-2000) / 1000.0) * 2.5
		tz := -0.1 - float64(splitmix64(&rng)%4500)*0.01 // spans across near/far planes
		ax := float64(splitmix64(&rng)%6283) * 0.001
		ay := float64(splitmix64(&rng)%6283) * 0.001

		model := Mat4Mul(MakeTranslate(tx, ty, tz), Mat4Mul(MakeRotY(ay), MakeRotX(ax)))
		mvp := Mat4Mul(proj, model)

		for k := 0; k < nSides; k++ {
			theta := (2.0 * math.Pi * float64(k)) / float64(nSides)
			lx := radius * math.Cos(theta)
			ly := radius * math.Sin(theta)
			cx, cy, cz, cw := Mat4Transform(mvp, lx, ly, 0.0, 1.0)
			polyBuf[k] = Vertex{
				X: cx, Y: cy, Z: cz, W: cw,
				U: 0.5 + 0.5*math.Cos(theta),
				V: 0.5 + 0.5*math.Sin(theta),
				R: float64(k) / float64(nSides),
				G: 1.0 - float64(k)/float64(nSides),
				B: 0.5,
			}
		}

		out := gClipper.ClipPolygon(polyBuf[:nSides])
		if len(out) >= 3 {
			totalClippedPolys++
			totalClippedVerts += uint64(len(out))
			area := ComputeNDCArea(out)
			checksum = fnv1a64(checksum, uint64(len(out)))
			checksum = fnv1a64(checksum, uint64(int64(area*1e6)))
			for j := 0; j < len(out); j++ {
				invW := 1.0 / out[j].W
				checksum = fnv1a64(checksum, uint64(int64(out[j].X*invW*1e5)))
				checksum = fnv1a64(checksum, uint64(int64(out[j].Y*invW*1e5)))
				checksum = fnv1a64(checksum, uint64(int64(out[j].U*1e5)))
			}
		}
	}

	checksum = fnv1a64(checksum, totalClippedPolys)
	checksum = fnv1a64(checksum, totalClippedVerts)
	return checksum
}

func main() {}
