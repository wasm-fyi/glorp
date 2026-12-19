package main

import "math"

const (
	GridN  = 64
	Ghost  = 2
	Stride = GridN + 2*Ghost // 68
	Total  = Stride * Stride
)

type FVMGrid struct {
	q     [Total]float64
	qNext [Total]float64
	sx    [Total]float64
	sy    [Total]float64
	qL    [Total]float64
	qR    [Total]float64
	qB    [Total]float64
	qT    [Total]float64
	fluxX [Total]float64
	fluxY [Total]float64
	uFace [Total]float64 // u at right face (i+1/2, j)
	vFace [Total]float64 // v at top face (i, j+1/2)
}

func (g *FVMGrid) idx(i, j int) int {
	return j*Stride + i
}

func (g *FVMGrid) fillPeriodicGhost() {
	// Horizontal periodic wrap
	for j := Ghost; j < Ghost+GridN; j++ {
		row := j * Stride
		for k := 0; k < Ghost; k++ {
			g.q[row+k] = g.q[row+GridN+k]
			g.q[row+Ghost+GridN+k] = g.q[row+Ghost+k]
		}
	}
	// Vertical periodic wrap (including corners)
	for k := 0; k < Ghost; k++ {
		dstBot := k * Stride
		srcBot := (GridN + k) * Stride
		dstTop := (Ghost + GridN + k) * Stride
		srcTop := (Ghost + k) * Stride
		for i := 0; i < Stride; i++ {
			g.q[dstBot+i] = g.q[srcBot+i]
			g.q[dstTop+i] = g.q[srcTop+i]
		}
	}
}

func (g *FVMGrid) initLeVequeProfile() {
	dx := 1.0 / float64(GridN)
	for j := 0; j < GridN; j++ {
		y := (float64(j) + 0.5) * dx
		for i := 0; i < GridN; i++ {
			x := (float64(i) + 0.5) * dx
			val := 0.0

			// 1) Zalesak slotted cylinder centered at (0.5, 0.75), radius 0.15
			rx := x - 0.5
			ry := y - 0.75
			rCyl := math.Sqrt(rx*rx + ry*ry)
			if rCyl <= 0.15 && !(math.Abs(rx) < 0.025 && y < 0.85) {
				val += 1.0
			}

			// 2) Smooth cosine bell centered at (0.25, 0.5), radius 0.15
			bx := x - 0.25
			by := y - 0.5
			rBell := math.Sqrt(bx*bx+by*by) / 0.15
			if rBell < 1.0 {
				val += 0.25 * (1.0 + math.Cos(math.Pi*rBell))
			}

			// 3) Sharp conical peak centered at (0.5, 0.25), radius 0.15
			cx := x - 0.5
			cy := y - 0.25
			rCone := math.Sqrt(cx*cx+cy*cy) / 0.15
			if rCone < 1.0 {
				val += 1.0 - rCone
			}

			g.q[g.idx(i+Ghost, j+Ghost)] = val
		}
	}
}

func (g *FVMGrid) initVortexProfile() {
	dx := 1.0 / float64(GridN)
	for j := 0; j < GridN; j++ {
		y := (float64(j) + 0.5) * dx
		for i := 0; i < GridN; i++ {
			x := (float64(i) + 0.5) * dx
			rx := x - 0.5
			ry := y - 0.75
			r := math.Sqrt(rx*rx+ry*ry) / 0.15
			val := 0.0
			if r < 1.0 {
				val = 0.5 * (1.0 + math.Cos(math.Pi*r))
			}
			g.q[g.idx(i+Ghost, j+Ghost)] = val
		}
	}
}

func (g *FVMGrid) stepMUSCLHancock(t, dt, period float64, flow FlowKind, lim LimiterKind) {
	dx := 1.0 / float64(GridN)
	invDx := float64(GridN)
	halfDtInvDx := 0.5 * dt * invDx

	g.fillPeriodicGhost()

	// Evaluate midpoint velocity (t + 0.5*dt) at staggered faces
	tMid := t + 0.5*dt
	for j := Ghost - 1; j <= Ghost+GridN; j++ {
		yc := (float64(j-Ghost) + 0.5) * dx
		yf := float64(j-Ghost+1) * dx
		for i := Ghost - 1; i <= Ghost+GridN; i++ {
			xf := float64(i-Ghost+1) * dx
			xc := (float64(i-Ghost) + 0.5) * dx
			u, _ := evalVelocity(xf, yc, tMid, period, flow)
			_, v := evalVelocity(xc, yf, tMid, period, flow)
			id := g.idx(i, j)
			g.uFace[id] = u
			g.vFace[id] = v
		}
	}

	// Stage 1: TVD slope reconstruction & half-step Hancock predictor in cells [Ghost-1 .. Ghost+GridN]
	for j := Ghost - 1; j <= Ghost+GridN; j++ {
		for i := Ghost - 1; i <= Ghost+GridN; i++ {
			id := g.idx(i, j)
			qc := g.q[id]
			sx := tvdSlope(qc-g.q[id-1], g.q[id+1]-qc, lim)
			sy := tvdSlope(qc-g.q[id-Stride], g.q[id+Stride]-qc, lim)
			g.sx[id] = sx
			g.sy[id] = sy

			// Interface values before predictor update
			qLm := qc - 0.5*sx
			qRp := qc + 0.5*sx
			qBm := qc - 0.5*sy
			qTp := qc + 0.5*sy

			uL := g.uFace[id-1]
			uR := g.uFace[id]
			vB := g.vFace[id-Stride]
			vT := g.vFace[id]

			// Conservative half-step predictor: -dt/(2*dx) * div(f)
			divTerm := halfDtInvDx * ((uR*qRp - uL*qLm) + (vT*qTp - vB*qBm))
			g.qL[id] = qLm - divTerm
			g.qR[id] = qRp - divTerm
			g.qB[id] = qBm - divTerm
			g.qT[id] = qTp - divTerm
		}
	}

	// Stage 2: Kurganov-Tadmor central-upwind numerical fluxes at interfaces
	for j := Ghost; j < Ghost+GridN; j++ {
		for i := Ghost - 1; i < Ghost+GridN; i++ {
			id := g.idx(i, j)
			qMinus := g.qR[id]
			qPlus := g.qL[id+1]
			u := g.uFace[id]
			aMax := math.Abs(u)
			g.fluxX[id] = 0.5 * (u*(qMinus+qPlus) - aMax*(qPlus-qMinus))
		}
	}
	for j := Ghost - 1; j < Ghost+GridN; j++ {
		for i := Ghost; i < Ghost+GridN; i++ {
			id := g.idx(i, j)
			qMinus := g.qT[id]
			qPlus := g.qB[id+Stride]
			v := g.vFace[id]
			aMax := math.Abs(v)
			g.fluxY[id] = 0.5 * (v*(qMinus+qPlus) - aMax*(qPlus-qMinus))
		}
	}

	// Stage 3: Conservative finite-volume update
	dtInvDx := dt * invDx
	for j := Ghost; j < Ghost+GridN; j++ {
		for i := Ghost; i < Ghost+GridN; i++ {
			id := g.idx(i, j)
			dfx := g.fluxX[id] - g.fluxX[id-1]
			dfy := g.fluxY[id] - g.fluxY[id-Stride]
			g.qNext[id] = g.q[id] - dtInvDx*(dfx+dfy)
		}
	}
	for j := Ghost; j < Ghost+GridN; j++ {
		row := j * Stride
		for i := Ghost; i < Ghost+GridN; i++ {
			g.q[row+i] = g.qNext[row+i]
		}
	}
}

func (g *FVMGrid) maxWaveSpeed(t, period float64, flow FlowKind) float64 {
	dx := 1.0 / float64(GridN)
	umax := 1e-6
	for j := 0; j < GridN; j += 4 {
		y := (float64(j) + 0.5) * dx
		for i := 0; i < GridN; i += 4 {
			x := (float64(i) + 0.5) * dx
			u, v := evalVelocity(x, y, t, period, flow)
			s := math.Abs(u) + math.Abs(v)
			if s > umax {
				umax = s
			}
		}
	}
	return umax
}

func (g *FVMGrid) diagnostics() (mass, l2, minV, maxV float64) {
	minV = 1e300
	maxV = -1e300
	dx2 := 1.0 / float64(GridN*GridN)
	for j := Ghost; j < Ghost+GridN; j++ {
		row := j * Stride
		for i := Ghost; i < Ghost+GridN; i++ {
			v := g.q[row+i]
			mass += v * dx2
			l2 += v * v * dx2
			if v < minV {
				minV = v
			}
			if v > maxV {
				maxV = v
			}
		}
	}
	l2 = math.Sqrt(l2)
	return
}
