package main

import "math"

type icpWorkspace struct {
	tgtX, tgtY, tgtZ [MaxPoints]float64
	srcX, srcY, srcZ [MaxPoints]float64
	wrkX, wrkY, wrkZ [MaxPoints]float64
	corrIdx          [MaxPoints]int32
	corrValid        [MaxPoints]uint8
	tree             KDTree
}

type icpResult struct {
	pose    SE3
	rmsErr  float64
	inliers int32
	iters   int32
}

func splitMix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func randFloat(state *uint64) float64 {
	return float64(splitMix64(state)>>11) * (1.0 / 9007199254740992.0)
}

func randSigned(state *uint64) float64 {
	return randFloat(state)*2.0 - 1.0
}

// generateDepthScan creates a deterministic 3D RGB-D tabletop + wall + object scan.
func generateDepthScan(
	outX, outY, outZ []float64,
	seed uint64,
	pose SE3,
	noiseAmp float64,
) int {
	rng := seed
	idx := 0

	// 1. Tabletop plane (160 pts)
	for i := 0; i < 160 && idx < MaxPoints; i++ {
		x := 0.8 + randSigned(&rng)*0.9
		y := randSigned(&rng) * 0.9
		z := -0.35 + 0.04*x + randSigned(&rng)*noiseAmp
		p := vecAdd(mat3Vec(pose.R, Vec3{x, y, z}), pose.T)
		outX[idx], outY[idx], outZ[idx] = p[0], p[1], p[2]
		idx++
	}

	// 2. Back wall (110 pts)
	for i := 0; i < 110 && idx < MaxPoints; i++ {
		x := 1.72 + randSigned(&rng)*noiseAmp
		y := randSigned(&rng) * 1.1
		z := -0.35 + randFloat(&rng)*1.1
		p := vecAdd(mat3Vec(pose.R, Vec3{x, y, z}), pose.T)
		outX[idx], outY[idx], outZ[idx] = p[0], p[1], p[2]
		idx++
	}

	// 3. Cylinder object on tabletop (96 pts)
	for i := 0; i < 96 && idx < MaxPoints; i++ {
		theta := randSigned(&rng) * math.Pi
		rad := 0.19 + randSigned(&rng)*noiseAmp
		x := 0.95 + rad*math.Cos(theta)
		y := -0.28 + rad*math.Sin(theta)
		z := -0.32 + randFloat(&rng)*0.48
		p := vecAdd(mat3Vec(pose.R, Vec3{x, y, z}), pose.T)
		outX[idx], outY[idx], outZ[idx] = p[0], p[1], p[2]
		idx++
	}

	// 4. Angled box on tabletop (96 pts)
	for i := 0; i < 96 && idx < MaxPoints; i++ {
		face := splitMix64(&rng) % 3
		u := randSigned(&rng) * 0.18
		v := randSigned(&rng) * 0.18
		var lx, ly, lz float64
		switch face {
		case 0:
			lx, ly, lz = -0.18, u, v
		case 1:
			lx, ly, lz = u, 0.18, v
		default:
			lx, ly, lz = u, v, 0.22
		}
		x := 0.72 + 0.866*lx - 0.5*ly + randSigned(&rng)*noiseAmp
		y := 0.34 + 0.5*lx + 0.866*ly + randSigned(&rng)*noiseAmp
		z := -0.13 + lz + randSigned(&rng)*noiseAmp
		p := vecAdd(mat3Vec(pose.R, Vec3{x, y, z}), pose.T)
		outX[idx], outY[idx], outZ[idx] = p[0], p[1], p[2]
		idx++
	}

	return idx
}

// runPointToPointICP performs Besl-McKay SVD point-to-point ICP with KD-tree matching.
func runPointToPointICP(
	ws *icpWorkspace,
	nSrc, nTgt int,
	initPose SE3,
	maxCorrDist float64,
	maxIters int,
) icpResult {
	ws.tree.Build(ws.tgtX[:nTgt], ws.tgtY[:nTgt], ws.tgtZ[:nTgt], nTgt)

	pose := initPose
	maxDist2 := maxCorrDist * maxCorrDist
	prevRms := 1e30
	var lastRms float64
	var lastInliers int32
	itersUsed := int32(0)

	for iter := 0; iter < maxIters; iter++ {
		itersUsed++
		transformPointsSoA(
			ws.srcX[:nSrc], ws.srcY[:nSrc], ws.srcZ[:nSrc],
			ws.wrkX[:nSrc], ws.wrkY[:nSrc], ws.wrkZ[:nSrc],
			nSrc, pose,
		)

		var sumPx, sumPy, sumPz float64
		var sumQx, sumQy, sumQz float64
		var sumErr2 float64
		var inliers int32

		for i := 0; i < nSrc; i++ {
			px, py, pz := ws.wrkX[i], ws.wrkY[i], ws.wrkZ[i]
			bestIdx, d2 := ws.tree.Nearest(px, py, pz)
			if bestIdx >= 0 && d2 <= maxDist2 {
				ws.corrIdx[i] = bestIdx
				ws.corrValid[i] = 1
				sumPx += px
				sumPy += py
				sumPz += pz
				sumQx += ws.tgtX[bestIdx]
				sumQy += ws.tgtY[bestIdx]
				sumQz += ws.tgtZ[bestIdx]
				sumErr2 += d2
				inliers++
			} else {
				ws.corrValid[i] = 0
			}
		}

		if inliers < 12 {
			break
		}

		invN := 1.0 / float64(inliers)
		muP := Vec3{sumPx * invN, sumPy * invN, sumPz * invN}
		muQ := Vec3{sumQx * invN, sumQy * invN, sumQz * invN}

		// Accumulate 3x3 cross-covariance H = sum (p_i - muP) * (q_i - muQ)^T
		// Process 4-element lanes when contiguous valid entries exist to aid SIMD vectorization.
		var h00, h01, h02 float64
		var h10, h11, h12 float64
		var h20, h21, h22 float64

		i := 0
		for ; i+3 < nSrc; i += 4 {
			if ws.corrValid[i]&ws.corrValid[i+1]&ws.corrValid[i+2]&ws.corrValid[i+3] == 1 {
				for k := 0; k < 4; k++ {
					idx := i + k
					qi := ws.corrIdx[idx]
					dxp := ws.wrkX[idx] - muP[0]
					dyp := ws.wrkY[idx] - muP[1]
					dzp := ws.wrkZ[idx] - muP[2]
					dxq := ws.tgtX[qi] - muQ[0]
					dyq := ws.tgtY[qi] - muQ[1]
					dzq := ws.tgtZ[qi] - muQ[2]
					h00 += dxp * dxq
					h01 += dxp * dyq
					h02 += dxp * dzq
					h10 += dyp * dxq
					h11 += dyp * dyq
					h12 += dyp * dzq
					h20 += dzp * dxq
					h21 += dzp * dyq
					h22 += dzp * dzq
				}
			} else {
				for k := 0; k < 4; k++ {
					idx := i + k
					if ws.corrValid[idx] == 0 {
						continue
					}
					qi := ws.corrIdx[idx]
					dxp := ws.wrkX[idx] - muP[0]
					dyp := ws.wrkY[idx] - muP[1]
					dzp := ws.wrkZ[idx] - muP[2]
					dxq := ws.tgtX[qi] - muQ[0]
					dyq := ws.tgtY[qi] - muQ[1]
					dzq := ws.tgtZ[qi] - muQ[2]
					h00 += dxp * dxq
					h01 += dxp * dyq
					h02 += dxp * dzq
					h10 += dyp * dxq
					h11 += dyp * dyq
					h12 += dyp * dzq
					h20 += dzp * dxq
					h21 += dzp * dyq
					h22 += dzp * dzq
				}
			}
		}
		for ; i < nSrc; i++ {
			if ws.corrValid[i] == 0 {
				continue
			}
			qi := ws.corrIdx[i]
			dxp := ws.wrkX[i] - muP[0]
			dyp := ws.wrkY[i] - muP[1]
			dzp := ws.wrkZ[i] - muP[2]
			dxq := ws.tgtX[qi] - muQ[0]
			dyq := ws.tgtY[qi] - muQ[1]
			dzq := ws.tgtZ[qi] - muQ[2]
			h00 += dxp * dxq
			h01 += dxp * dyq
			h02 += dxp * dzq
			h10 += dyp * dxq
			h11 += dyp * dyq
			h12 += dyp * dzq
			h20 += dzp * dxq
			h21 += dzp * dyq
			h22 += dzp * dzq
		}

		H := Mat3{
			h00, h01, h02,
			h10, h11, h12,
			h20, h21, h22,
		}
		U, _, V := svd3x3(H)
		dR := mat3MulTransposeRight(V, U)
		if mat3Det(dR) < 0 {
			V[2] = -V[2]
			V[5] = -V[5]
			V[8] = -V[8]
			dR = mat3MulTransposeRight(V, U)
		}
		dT := vecSub(muQ, mat3Vec(dR, muP))
		pose = se3Compose(SE3{R: dR, T: dT}, pose)

		lastRms = math.Sqrt(sumErr2 * invN)
		lastInliers = inliers
		if math.Abs(prevRms-lastRms) < 1e-6 && iter >= 4 {
			break
		}
		prevRms = lastRms
	}

	return icpResult{
		pose:    pose,
		rmsErr:  lastRms,
		inliers: lastInliers,
		iters:   itersUsed,
	}
}
