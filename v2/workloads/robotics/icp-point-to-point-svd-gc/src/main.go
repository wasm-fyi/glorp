package main

import "math"

var gIcpWs icpWorkspace

func mix64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	h ^= h >> 33
	return h
}

func quantMix(h uint64, v, scale float64) uint64 {
	s := v * scale
	if s > 2147483000.0 {
		s = 2147483000.0
	} else if s < -2147483000.0 {
		s = -2147483000.0
	}
	q := int32(math.Round(s))
	return mix64(h, uint64(uint32(q)))
}

//go:wasmexport benchmark
func benchmark() uint64 {
	hash := uint64(14695981039346656037)

	// Four consecutive RGB-D frame pairs with distinct ground-truth SE(3) motions
	gtRot := [4]Vec3{
		{0.05, -0.04, 0.14},
		{-0.06, 0.05, -0.18},
		{0.04, 0.07, 0.12},
		{-0.05, -0.06, 0.20},
	}
	gtTrans := [4]Vec3{
		{0.11, -0.08, 0.04},
		{-0.14, 0.09, -0.03},
		{0.09, 0.12, 0.05},
		{-0.10, -0.11, 0.06},
	}

	for scan := 0; scan < 4; scan++ {
		gtPose := SE3{
			R: rodriguesExp(gtRot[scan]),
			T: gtTrans[scan],
		}
		idPose := SE3{R: mat3Identity(), T: Vec3{0, 0, 0}}

		nTgt := generateDepthScan(
			gIcpWs.tgtX[:], gIcpWs.tgtY[:], gIcpWs.tgtZ[:],
			0x243F6A8885A308D3+uint64(scan)*101,
			idPose, 0.002,
		)
		nSrc := generateDepthScan(
			gIcpWs.srcX[:], gIcpWs.srcY[:], gIcpWs.srcZ[:],
			0x13198A2E03707344+uint64(scan)*137,
			gtPose, 0.0025,
		)

		// Initial odometry estimate perturbed away from inverse gtPose
		initRot := Vec3{-gtRot[scan][0] * 0.5, -gtRot[scan][1] * 0.5, -gtRot[scan][2] * 0.5}
		initT := Vec3{-gtTrans[scan][0] * 0.55, -gtTrans[scan][1] * 0.55, -gtTrans[scan][2] * 0.55}
		initPose := SE3{R: rodriguesExp(initRot), T: initT}

		res := runPointToPointICP(&gIcpWs, nSrc, nTgt, initPose, 0.35, 32)

		// Verify composed pose is close to identity (gtPose aligned back to idPose)
		errPose := se3Compose(res.pose, gtPose)
		tErr := vecNorm(errPose.T)
		traceErr := math.Abs((errPose.R[0] + errPose.R[4] + errPose.R[8]) - 3.0)
		if tErr > 0.04 || traceErr > 0.02 || res.inliers < 380 {
			return 0xDEAD0001 ^ uint64(scan)
		}

		for i := 0; i < 3; i++ {
			hash = quantMix(hash, res.pose.T[i], 100000.0)
			for j := 0; j < 3; j++ {
				hash = quantMix(hash, res.pose.R[i*3+j], 100000.0)
			}
		}
		hash = quantMix(hash, res.rmsErr, 100000.0)
		hash = mix64(hash, uint64(res.inliers))
		hash = mix64(hash, uint64(res.iters))
	}

	return hash
}

func main() {}
