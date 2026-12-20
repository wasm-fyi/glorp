package main

import "math"

var g_ctx = newNVGcontext()

func fnv64(h, v uint64) uint64 {
	return (h ^ v) * 1099511628211
}

func quantF32(v float32) uint64 {
	s := float64(v) * 10000.0
	if s >= 0 {
		return uint64(int64(s + 0.5))
	}
	return uint64(int64(s - 0.5))
}

func hashVertices(h uint64, ctx *NVGcontext) (uint64, bool) {
	if len(ctx.Verts) == 0 {
		return 0, false
	}
	h = fnv64(h, uint64(len(ctx.Paths)))
	h = fnv64(h, uint64(len(ctx.Verts)))
	for _, p := range ctx.Paths {
		h = fnv64(h, uint64(p.Count))
		h = fnv64(h, uint64(p.NBevel))
		h = fnv64(h, uint64(p.FillCount))
		h = fnv64(h, uint64(p.StrokeCount))
	}
	for _, v := range ctx.Verts {
		if math.IsNaN(float64(v.X)) || math.IsNaN(float64(v.Y)) || v.U < -0.01 || v.U > 1.01 || v.V < -0.01 || v.V > 1.01 {
			return 0, false
		}
		h = fnv64(h, quantF32(v.X))
		h = fnv64(h, quantF32(v.Y))
		h = fnv64(h, quantF32(v.U))
		h = fnv64(h, quantF32(v.V))
	}
	return h, true
}

func runNanoVGWorkload() uint64 {
	h := uint64(14695981039346656037)
	ctx := g_ctx

	// 1. Rounded-rect UI card with inner CW cutout hole -> Fill + AA fringe
	ctx.BeginPath()
	ctx.RoundedRect(10, 10, 220, 140, 18)
	ctx.PathWinding(WindingCCW)
	ctx.RoundedRect(40, 35, 160, 90, 10)
	ctx.PathWinding(WindingCW)
	ctx.ExpandFill(1.0, JoinMiter, 4.0)
	var ok bool
	if h, ok = hashVertices(h, ctx); !ok {
		return 0xDEAD0001
	}

	// 2. Concave Bezier emblem crest -> Stencil-fan Fill + AA fringe
	ctx.BeginPath()
	ctx.MoveTo(100, 10)
	ctx.BezierTo(160, 20, 190, 80, 140, 160)
	ctx.QuadTo(100, 130, 60, 160)
	ctx.BezierTo(10, 80, 40, 20, 100, 10)
	ctx.ClosePath()
	ctx.ExpandFill(1.25, JoinBevel, 3.0)
	if h, ok = hashVertices(h, ctx); !ok {
		return 0xDEAD0002
	}

	// 3. Thick stroked waveform with acute hairpins (Butt+Miter, Square+Bevel, Round+Round)
	buildWave := func() {
		ctx.BeginPath()
		ctx.MoveTo(12, 90)
		ctx.LineTo(38, 14)
		ctx.LineTo(56, 94) // acute spike triggers miter limit fallback
		ctx.BezierTo(84, 10, 118, 150, 146, 55)
		ctx.QuadTo(175, 10, 205, 85)
		ctx.LineTo(235, 25)
	}

	buildWave()
	ctx.ExpandStroke(7.5, 1.0, CapButt, JoinMiter, 2.2)
	if h, ok = hashVertices(h, ctx); !ok {
		return 0xDEAD0003
	}

	buildWave()
	ctx.ExpandStroke(7.5, 1.0, CapSquare, JoinBevel, 2.2)
	if h, ok = hashVertices(h, ctx); !ok {
		return 0xDEAD0004
	}

	buildWave()
	ctx.ExpandStroke(7.5, 1.0, CapRound, JoinRound, 2.2)
	if h, ok = hashVertices(h, ctx); !ok {
		return 0xDEAD0005
	}

	// 4. Closed 7-pointed star stroke with Round joins
	ctx.BeginPath()
	for i := 0; i < 14; i++ {
		r := float32(65.0)
		if (i & 1) == 1 {
			r = 24.0
		}
		ang := float64(i) * (math.Pi / 7.0)
		px := float32(100.0 + float64(r)*math.Cos(ang))
		py := float32(100.0 + float64(r)*math.Sin(ang))
		if i == 0 {
			ctx.MoveTo(px, py)
		} else {
			ctx.LineTo(px, py)
		}
	}
	ctx.ClosePath()
	ctx.ExpandStroke(5.0, 1.0, CapButt, JoinRound, 3.0)
	if h, ok = hashVertices(h, ctx); !ok {
		return 0xDEAD0006
	}

	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	return runNanoVGWorkload()
}

func main() {}
