package main

const (
	CanvasW = 256
	CanvasH = 256
)

var (
	gFb   [CanvasW * CanvasH * 4]byte
	gGrid [17][17]Vertex
)

func buildMeshNodePos(gx, gy int) Vec2 {
	x := float32(16 + gx*74)
	y := float32(16 + gy*74)
	if gx == 1 && gy == 1 {
		x += 14.0
		y -= 10.0
	} else if gx == 2 && gy == 1 {
		x -= 12.0
		y += 12.0
	} else if gx == 1 && gy == 2 {
		x -= 8.0
		y -= 10.0
	}
	return Vec2{X: x, Y: y}
}

func makeHCurve(a, b Vec2, bulge float32) CubicVec2 {
	dx := b.X - a.X
	dy := b.Y - a.Y
	return CubicVec2{
		P: [4]Vec2{
			a,
			{X: a.X + dx*0.33, Y: a.Y + dy*0.33 + bulge},
			{X: a.X + dx*0.67, Y: a.Y + dy*0.67 - bulge},
			b,
		},
	}
}

func makeVCurve(a, b Vec2, bulge float32) CubicVec2 {
	dx := b.X - a.X
	dy := b.Y - a.Y
	return CubicVec2{
		P: [4]Vec2{
			a,
			{X: a.X + dx*0.33 + bulge, Y: a.Y + dy*0.33},
			{X: a.X + dx*0.67 - bulge, Y: a.Y + dy*0.67},
			b,
		},
	}
}

//go:wasmexport benchmark
func benchmark() uint64 {
	for i := 0; i < len(gFb); i += 4 {
		gFb[i+0] = 18
		gFb[i+1] = 20
		gFb[i+2] = 28
		gFb[i+3] = 255
	}

	palette := [4][4]Color4{
		{{0.12, 0.14, 0.38, 1}, {0.82, 0.22, 0.45, 1}, {0.98, 0.56, 0.20, 1}, {0.99, 0.88, 0.42, 1}},
		{{0.10, 0.48, 0.62, 1}, {0.35, 0.82, 0.68, 1}, {0.94, 0.42, 0.52, 1}, {0.88, 0.24, 0.72, 1}},
		{{0.24, 0.18, 0.58, 1}, {0.16, 0.68, 0.88, 1}, {0.62, 0.90, 0.48, 1}, {0.96, 0.72, 0.30, 1}},
		{{0.42, 0.12, 0.46, 1}, {0.86, 0.32, 0.38, 1}, {0.95, 0.80, 0.52, 1}, {0.32, 0.78, 0.86, 1}},
	}

	// Render 3x3 connected Coons patch mesh
	for py := 0; py < 3; py++ {
		for px := 0; px < 3; px++ {
			p00 := buildMeshNodePos(px, py)
			p10 := buildMeshNodePos(px+1, py)
			p01 := buildMeshNodePos(px, py+1)
			p11 := buildMeshNodePos(px+1, py+1)

			bTop := float32(((px+py)%2)*2-1) * 14.0
			bBot := float32(((px+py+1)%2)*2-1) * 14.0
			bLeft := float32(((px*2+py)%2)*2-1) * 12.0
			bRight := float32(((px*2+py+2)%2)*2-1) * 12.0

			c00 := palette[py][px]
			c10 := palette[py][px+1]
			c01 := palette[py+1][px]
			c11 := palette[py+1][px+1]

			patch := CoonsPatch{
				Top:     makeHCurve(p00, p10, bTop),
				Bottom:  makeHCurve(p01, p11, bBot),
				Left:    makeVCurve(p00, p01, bLeft),
				Right:   makeVCurve(p10, p11, bRight),
				CTop:    makeEdgeColor(c00, c10, 0.06),
				CBottom: makeEdgeColor(c01, c11, -0.06),
				CLeft:   makeEdgeColor(c00, c01, 0.04),
				CRight:  makeEdgeColor(c10, c11, -0.04),
			}
			RasterizePatch(&patch, &gGrid, 16, gFb[:], CanvasW, CanvasH)
		}
	}

	h := uint64(14695981039346656037)
	for i := 0; i < len(gFb); i++ {
		h ^= uint64(gFb[i])
		h *= 1099511628211
	}
	return h
}

func main() {}
