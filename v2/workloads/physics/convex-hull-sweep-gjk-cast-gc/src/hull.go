package main

import (
	"math"
	"slices"
)

const MaxHullVerts = 32

type ConvexHull struct {
	Verts  [MaxHullVerts]Vec3
	Count  int
	Radius float64
}

func cmpVec3(a, b Vec3) int {
	if a.X < b.X {
		return -1
	}
	if a.X > b.X {
		return 1
	}
	if a.Y < b.Y {
		return -1
	}
	if a.Y > b.Y {
		return 1
	}
	if a.Z < b.Z {
		return -1
	}
	if a.Z > b.Z {
		return 1
	}
	return 0
}

func (h *ConvexHull) finalize() {
	slices.SortFunc(h.Verts[:h.Count], cmpVec3)
	maxSq := 0.0
	for i := 0; i < h.Count; i++ {
		d2 := h.Verts[i].LenSq()
		if d2 > maxSq {
			maxSq = d2
		}
	}
	h.Radius = math.Sqrt(maxSq)
}

// SupportWorld returns the extreme vertex in world space along direction dir.
func (h *ConvexHull) SupportWorld(pose Pose, dir Vec3) Vec3 {
	localDir := pose.Rot.InvRotate(dir)
	bestIdx := 0
	bestDot := h.Verts[0].Dot(localDir)
	for i := 1; i < h.Count; i++ {
		d := h.Verts[i].Dot(localDir)
		if d > bestDot {
			bestDot = d
			bestIdx = i
		}
	}
	return pose.Pos.Add(pose.Rot.Rotate(h.Verts[bestIdx]))
}

func initBoxHull(h *ConvexHull, hx, hy, hz float64) {
	k := 0
	for sx := -1; sx <= 1; sx += 2 {
		for sy := -1; sy <= 1; sy += 2 {
			for sz := -1; sz <= 1; sz += 2 {
				h.Verts[k] = Vec3{float64(sx) * hx, float64(sy) * hy, float64(sz) * hz}
				k++
			}
		}
	}
	h.Count = k
	h.finalize()
}

func initFibonacciPolyHull(h *ConvexHull, n int, rx, ry, rz float64) {
	if n > MaxHullVerts {
		n = MaxHullVerts
	}
	golden := math.Pi * (3.0 - math.Sqrt(5.0))
	for i := 0; i < n; i++ {
		y := 1.0 - (float64(i)/float64(n-1))*2.0
		r := math.Sqrt(math.Max(0.0, 1.0-y*y))
		theta := golden * float64(i)
		h.Verts[i] = Vec3{
			math.Cos(theta) * r * rx,
			y * ry,
			math.Sin(theta) * r * rz,
		}
	}
	h.Count = n
	h.finalize()
}

func initFrustumHull(h *ConvexHull, rBot, rTop, halfH float64, sides int) {
	if sides*2 > MaxHullVerts {
		sides = MaxHullVerts / 2
	}
	k := 0
	for i := 0; i < sides; i++ {
		a := 2.0 * math.Pi * float64(i) / float64(sides)
		ca, sa := math.Cos(a), math.Sin(a)
		h.Verts[k] = Vec3{ca * rBot, -halfH, sa * rBot}
		k++
		h.Verts[k] = Vec3{ca * rTop, halfH, sa * rTop}
		k++
	}
	h.Count = k
	h.finalize()
}

func initSkewedTetraHull(h *ConvexHull, s float64) {
	h.Verts[0] = Vec3{-s, -0.6 * s, -0.5 * s}
	h.Verts[1] = Vec3{1.2 * s, -0.5 * s, -0.4 * s}
	h.Verts[2] = Vec3{0.1 * s, -0.5 * s, 1.3 * s}
	h.Verts[3] = Vec3{0.2 * s, 1.4 * s, 0.1 * s}
	h.Count = 4
	h.finalize()
}
