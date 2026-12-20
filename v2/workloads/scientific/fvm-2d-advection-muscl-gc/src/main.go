package main

import "math"

var g_grid FVMGrid

func fnv64(h, v uint64) uint64 {
	x := h
	w := v
	for i := 0; i < 8; i++ {
		x = (x ^ (w & 0xFF)) * 1099511628211
		w >>= 8
	}
	return x
}

func quant64(v, scale float64) uint64 {
	s := v * scale
	if s >= 0.0 {
		return uint64(int64(s + 0.5))
	}
	return uint64(int64(s - 0.5))
}

func runAdvection() uint64 {
	var h uint64 = 14695981039346656037
	dx := 1.0 / float64(GridN)

	// Scenario 1: Solid-body rotation of Zalesak slotted cylinder + bell + cone (Van Leer TVD)
	g_grid.initLeVequeProfile()
	m0, l20, _, _ := g_grid.diagnostics()
	t := 0.0
	tEnd1 := 0.25 // quarter revolution
	steps1 := 0
	for t < tEnd1-1e-12 && steps1 < 200 {
		umax := g_grid.maxWaveSpeed(t, 1.0, FlowSolidRotation)
		dt := 0.42 * dx / umax
		if t+dt > tEnd1 {
			dt = tEnd1 - t
		}
		g_grid.stepMUSCLHancock(t, dt, 1.0, FlowSolidRotation, LimiterVanLeer)
		t += dt
		steps1++
	}
	m1, l21, min1, max1 := g_grid.diagnostics()
	if math.Abs(m1-m0) > 1e-10 || min1 < -1e-6 || max1 > 1.05 {
		return 0xDEAD0001
	}
	h = fnv64(h, uint64(steps1))
	h = fnv64(h, quant64(m1, 1e10))
	h = fnv64(h, quant64(l21/l20, 1e9))
	h = fnv64(h, quant64(max1, 1e9))

	for j := Ghost; j < Ghost+GridN; j += 2 {
		row := j * Stride
		for i := Ghost; i < Ghost+GridN; i += 2 {
			h = fnv64(h, quant64(g_grid.q[row+i], 1e8))
		}
	}

	// Scenario 2: LeVeque time-reversing swirling vortex (MC limiter, full forward-backward period T=0.8)
	g_grid.initVortexProfile()
	mV0, _, _, _ := g_grid.diagnostics()
	var initCopy [Total]float64
	copy(initCopy[:], g_grid.q[:])

	t = 0.0
	period := 0.8
	steps2 := 0
	for t < period-1e-12 && steps2 < 240 {
		umax := g_grid.maxWaveSpeed(t, period, FlowSwirlingVortex)
		dt := 0.40 * dx / umax
		if t+dt > period {
			dt = period - t
		}
		g_grid.stepMUSCLHancock(t, dt, period, FlowSwirlingVortex, LimiterMC)
		t += dt
		steps2++
	}
	mV1, l2V1, _, maxV1 := g_grid.diagnostics()
	if math.Abs(mV1-mV0) > 1e-10 {
		return 0xDEAD0002
	}

	// Compute L1 time-reversibility error against initial cosine bell
	l1Err := 0.0
	dx2 := dx * dx
	for j := Ghost; j < Ghost+GridN; j++ {
		row := j * Stride
		for i := Ghost; i < Ghost+GridN; i++ {
			l1Err += math.Abs(g_grid.q[row+i]-initCopy[row+i]) * dx2
		}
	}
	h = fnv64(h, uint64(steps2))
	h = fnv64(h, quant64(mV1, 1e10))
	h = fnv64(h, quant64(l2V1, 1e9))
	h = fnv64(h, quant64(maxV1, 1e9))
	h = fnv64(h, quant64(l1Err, 1e9))

	for j := Ghost; j < Ghost+GridN; j += 2 {
		row := j * Stride
		for i := Ghost; i < Ghost+GridN; i += 2 {
			h = fnv64(h, quant64(g_grid.q[row+i], 1e8))
		}
	}

	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	return runAdvection()
}

func main() {}
