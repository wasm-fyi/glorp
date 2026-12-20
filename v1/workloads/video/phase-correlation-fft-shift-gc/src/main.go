package main

import (
	"encoding/binary"
	"hash/crc32"
	"math"
)

var (
	frameA    [N][N]float32
	frameB    [N][N]float32
	faRe      [N][N]float32
	faIm      [N][N]float32
	fbRe      [N][N]float32
	fbIm      [N][N]float32
	crossRe   [N][N]float32
	crossIm   [N][N]float32
	outBytes  [N * 16]byte
)

func evalTexture(x, y float64) float64 {
	// Rich broadband multi-frequency pattern + localized ring/landmark features
	v := 110.0 + 48.0*math.Sin(x*0.23)*math.Cos(y*0.27)
	v += 32.0 * math.Cos(x*0.41-y*0.37)
	v += 24.0 * math.Sin(x*0.71+y*0.53)
	dx := x - 31.0
	dy := y - 29.0
	r := math.Sqrt(dx*dx + dy*dy)
	v += 38.0 * math.Exp(-r*r/95.0) * math.Cos(r*0.85)
	return v
}

func synthesizeShiftedPair(shiftX, shiftY, gain, bias float64) {
	for y := 0; y < N; y++ {
		for x := 0; x < N; x++ {
			a := evalTexture(float64(x), float64(y))
			// Apply global translation + multiplicative gain + additive offset + vignette
			vignette := 1.0 - 0.0004*float64((x-32)*(x-32)+(y-32)*(y-32))
			b := evalTexture(float64(x)-shiftX, float64(y)-shiftY)*gain*vignette + bias
			frameA[y][x] = float32(a)
			frameB[y][x] = float32(b)
		}
	}
}

func estimateSubpixelShift() (dx float32, dy float32, peakVal float32) {
	// Apply 2D separable Hann window and clear imaginary planes
	for y := 0; y < N; y++ {
		wy := hann1D[y]
		for x := 0; x < N; x++ {
			w := wy * hann1D[x]
			faRe[y][x] = frameA[y][x] * w
			fbRe[y][x] = frameB[y][x] * w
			faIm[y][x] = 0
			fbIm[y][x] = 0
		}
	}

	fft2D(&faRe, &faIm, false)
	fft2D(&fbRe, &fbIm, false)

	// Normalized cross-power spectrum R = (FA * conj(FB)) / (|FA * conj(FB)| + eps)
	const eps = float32(1e-8)
	for y := 0; y < N; y++ {
		for x := 0; x < N; x++ {
			ar, ai := faRe[y][x], faIm[y][x]
			br, bi := fbRe[y][x], fbIm[y][x]
			// Note: FB * conj(FA) gives peak at (+shiftX, +shiftY)
			cr := br*ar + bi*ai
			ci := bi*ar - br*ai
			mag := float32(math.Sqrt(float64(cr*cr+ci*ci))) + eps
			crossRe[y][x] = cr / mag
			crossIm[y][x] = ci / mag
		}
	}

	fft2D(&crossRe, &crossIm, true)

	// Locate integer correlation peak
	bestX, bestY := 0, 0
	bestVal := float32(-1e30)
	for y := 0; y < N; y++ {
		for x := 0; x < N; x++ {
			v := crossRe[y][x]
			if v > bestVal {
				bestVal = v
				bestX = x
				bestY = y
			}
		}
	}

	// Quadratic 1D sub-pixel interpolation around peak in x and y (wrap-around mod N)
	xm := (bestX - 1 + N) & (N - 1)
	xp := (bestX + 1) & (N - 1)
	ym := (bestY - 1 + N) & (N - 1)
	yp := (bestY + 1) & (N - 1)

	rxm, rxc, rxp := crossRe[bestY][xm], bestVal, crossRe[bestY][xp]
	rym, ryc, ryp := crossRe[ym][bestX], bestVal, crossRe[yp][bestX]

	denomX := rxm - 2.0*rxc + rxp
	subX := float32(0.0)
	if math.Abs(float64(denomX)) > 1e-7 {
		subX = 0.5 * (rxm - rxp) / denomX
		if subX > 0.5 {
			subX = 0.5
		} else if subX < -0.5 {
			subX = -0.5
		}
	}

	denomY := rym - 2.0*ryc + ryp
	subY := float32(0.0)
	if math.Abs(float64(denomY)) > 1e-7 {
		subY = 0.5 * (rym - ryp) / denomY
		if subY > 0.5 {
			subY = 0.5
		} else if subY < -0.5 {
			subY = -0.5
		}
	}

	// Unwrap signed circular shift into [-N/2, N/2)
	sx := float32(bestX)
	if bestX >= N/2 {
		sx -= float32(N)
	}
	sy := float32(bestY)
	if bestY >= N/2 {
		sy -= float32(N)
	}

	return sx + subX, sy + subY, bestVal
}

//go:wasmexport benchmark
func benchmark() uint64 {
	initFFT()

	type testCase struct {
		sx, sy, gain, bias float64
	}
	cases := [4]testCase{
		{7.35, -4.62, 1.32, 24.0},
		{-11.78, 6.24, 0.78, -18.0},
		{15.42, 9.18, 1.45, 35.0},
		{-5.65, -13.33, 0.85, 12.0},
	}

	var hash uint64 = 14695981039346656037
	for _, tc := range cases {
		synthesizeShiftedPair(tc.sx, tc.sy, tc.gain, tc.bias)
		dx, dy, peak := estimateSubpixelShift()

		// Pack quantized shift estimates + correlation row slice into bytes for CRC32
		qx := int32(math.Round(float64(dx * 1024.0)))
		qy := int32(math.Round(float64(dy * 1024.0)))
		qp := int32(math.Round(float64(peak * 65536.0)))
		binary.LittleEndian.PutUint32(outBytes[0:4], uint32(qx))
		binary.LittleEndian.PutUint32(outBytes[4:8], uint32(qy))
		binary.LittleEndian.PutUint32(outBytes[8:12], uint32(qp))

		pos := 12
		for x := 0; x < N && pos+4 <= len(outBytes); x++ {
			v := int32(crossRe[x][x] * 32768.0)
			binary.LittleEndian.PutUint32(outBytes[pos:pos+4], uint32(v))
			pos += 4
		}

		c := crc32.ChecksumIEEE(outBytes[:pos])
		hash ^= uint64(c)
		hash *= 1099511628211
		hash ^= uint64(uint32(qx)) | (uint64(uint32(qy)) << 32)
		hash *= 1099511628211
	}

	return hash
}

func main() {}
