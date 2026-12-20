package main

import "math"

type CrbaWorkspace struct {
	XParent [NumBodies]PluckerXform
	Ic      [NumBodies]SpatialMat
	M       [NumBodies * NumBodies]float64
	CholL   [NumBodies * NumBodies]float64

	// Scratch matrices & RNEA buffers (avoiding any runtime.alloc heap escapes)
	TmpXMat SpatialMat
	TmpProd SpatialMat
	RneaV   [NumBodies]SpatialVec
	RneaA   [NumBodies]SpatialVec
	RneaF   [NumBodies]SpatialVec
}

func computeCRBA(tree *RigidBodyTree, q *[NumBodies]float64, ws *CrbaWorkspace) {
	for i := 0; i < NumBodies; i++ {
		computeJointTransform(&tree.Bodies[i], q[i], &ws.XParent[i])
		ws.Ic[i] = tree.Bodies[i].Ibody
	}

	for i := 0; i < NumBodies*NumBodies; i++ {
		ws.M[i] = 0.0
	}

	var f, fNext SpatialVec
	for i := NumBodies - 1; i >= 0; i-- {
		p := tree.Bodies[i].Parent
		if p >= 0 {
			accumulateInertiaBack(&ws.XParent[i], &ws.Ic[i], &ws.Ic[p], &ws.TmpXMat, &ws.TmpProd)
		}

		spatialMatMulVec(&ws.Ic[i], &tree.Bodies[i].S, &f)
		mii := spatialDot(&tree.Bodies[i].S, &f)
		ws.M[i*NumBodies+i] = mii

		j := i
		for tree.Bodies[j].Parent >= 0 {
			applyForceXformTranspose(&ws.XParent[j], &f, &fNext)
			f = fNext
			j = tree.Bodies[j].Parent
			mij := spatialDot(&f, &tree.Bodies[j].S)
			ws.M[i*NumBodies+j] = mij
			ws.M[j*NumBodies+i] = mij
		}
	}
}

func computeRNEA(
	tree *RigidBodyTree,
	ws *CrbaWorkspace,
	q, qd, qdd *[NumBodies]float64,
	gravityZ float64,
	tauOut *[NumBodies]float64,
) {
	aBase := SpatialVec{0, 0, 0, 0, 0, gravityZ}
	var vj, vp, ap, cor, ia, iv, vCrossIv, fp SpatialVec

	for i := 0; i < NumBodies; i++ {
		b := &tree.Bodies[i]
		computeJointTransform(b, q[i], &ws.XParent[i])
		for k := 0; k < 6; k++ {
			vj[k] = b.S[k] * qd[i]
		}

		if b.Parent < 0 {
			ws.RneaV[i] = vj
			applyMotionXform(&ws.XParent[i], &aBase, &ap)
			for k := 0; k < 6; k++ {
				ws.RneaA[i][k] = ap[k] + b.S[k]*qdd[i]
			}
		} else {
			applyMotionXform(&ws.XParent[i], &ws.RneaV[b.Parent], &vp)
			for k := 0; k < 6; k++ {
				ws.RneaV[i][k] = vp[k] + vj[k]
			}
			applyMotionXform(&ws.XParent[i], &ws.RneaA[b.Parent], &ap)
			spatialCrossMotion(&ws.RneaV[i], &vj, &cor)
			for k := 0; k < 6; k++ {
				ws.RneaA[i][k] = ap[k] + b.S[k]*qdd[i] + cor[k]
			}
		}

		spatialMatMulVec(&b.Ibody, &ws.RneaA[i], &ia)
		spatialMatMulVec(&b.Ibody, &ws.RneaV[i], &iv)
		spatialCrossForce(&ws.RneaV[i], &iv, &vCrossIv)
		for k := 0; k < 6; k++ {
			ws.RneaF[i][k] = ia[k] + vCrossIv[k]
		}
	}

	for i := NumBodies - 1; i >= 0; i-- {
		tauOut[i] = spatialDot(&tree.Bodies[i].S, &ws.RneaF[i])
		p := tree.Bodies[i].Parent
		if p >= 0 {
			applyForceXformTranspose(&ws.XParent[i], &ws.RneaF[i], &fp)
			for k := 0; k < 6; k++ {
				ws.RneaF[p][k] += fp[k]
			}
		}
	}
}

func choleskySPD(ws *CrbaWorkspace) (bool, float64) {
	for i := 0; i < NumBodies*NumBodies; i++ {
		ws.CholL[i] = 0.0
	}
	diagSum := 0.0
	for i := 0; i < NumBodies; i++ {
		for j := 0; j <= i; j++ {
			sum := ws.M[i*NumBodies+j]
			for k := 0; k < j; k++ {
				sum -= ws.CholL[i*NumBodies+k] * ws.CholL[j*NumBodies+k]
			}
			if i == j {
				if sum <= 1e-10 {
					return false, 0.0
				}
				d := math.Sqrt(sum)
				ws.CholL[i*NumBodies+j] = d
				diagSum += d
			} else {
				ws.CholL[i*NumBodies+j] = sum / ws.CholL[j*NumBodies+j]
			}
		}
	}
	return true, diagSum
}
