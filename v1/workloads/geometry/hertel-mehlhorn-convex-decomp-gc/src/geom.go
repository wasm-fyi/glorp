package main

const (
	MaxVerts     = 192
	MaxTriangles = MaxVerts - 2
	MaxDiagonals = MaxVerts - 3
)

type Point2 struct {
	X int64
	Y int64
}

func Cross2(a, b, c Point2) int64 {
	return (b.X-a.X)*(c.Y-a.Y) - (b.Y-a.Y)*(c.X-a.X)
}

func SignedArea2(pts []Point2) int64 {
	n := len(pts)
	var sum int64
	for i := 0; i < n; i++ {
		j := i + 1
		if j == n {
			j = 0
		}
		sum += pts[i].X*pts[j].Y - pts[i].Y*pts[j].X
	}
	return sum
}

func PointInTriangle(p, a, b, c Point2) bool {
	c1 := Cross2(a, b, p)
	c2 := Cross2(b, c, p)
	c3 := Cross2(c, a, p)
	return c1 >= 0 && c2 >= 0 && c3 >= 0
}

func CountReflexVertices(pts []Point2) int {
	n := len(pts)
	reflex := 0
	for i := 0; i < n; i++ {
		prev := i - 1
		if prev < 0 {
			prev = n - 1
		}
		next := i + 1
		if next == n {
			next = 0
		}
		if Cross2(pts[prev], pts[i], pts[next]) < 0 {
			reflex++
		}
	}
	return reflex
}
