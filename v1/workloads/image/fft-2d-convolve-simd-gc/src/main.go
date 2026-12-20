package main

import (
	"encoding/binary"
	"math"
)

var (
	gClean   [Total]float32
	gImgRe   [Total]float32
	gImgIm   [Total]float32
	gPsfRe   [Total]float32
	gPsfIm   [Total]float32
	gBlurRe  [Total]float32
	gBlurIm  [Total]float32
	gRestRe  [Total]float32
	gRestIm  [Total]float32
	gRowTmp  [N]float32
	gRowRe   [N]float32
	gRowIm   [N]float32
	gTmpRe   [Total]float32
	gTmpIm   [Total]float32
)

func fnv1a64(h, v uint64) uint64 {
	for s := uint(0); s < 64; s += 8 {
		h ^= (v >> s) & 0xFF
		h *= 1099511628211
	}
	return h
}

func synthesizeSharpImage(pass int) {
	for y := 0; y < N; y++ {
		for x := 0; x < N; x++ {
			val := float32(20.0)
			// Sharp rectangular step edges
			if x >= 10 && x < 28 && y >= 10 && y < 30 {
				val = 210.0
			}
			// High-frequency grid lines
			if x >= 34 && x < 56 && y >= 8 && y < 28 {
				if ((x + y + pass) & 3) == 0 {
					val = 240.0
				} else {
					val = 45.0
				}
			}
			// Concentric ring target
			dx := float64(x - 32)
			dy := float64(y - 44)
			r := math.Sqrt(dx*dx + dy*dy)
			if r < 14.0 {
				val = float32(130.0 + 95.0*math.Cos(r*1.1+float64(pass)*0.5))
			}
			idx := y*N + x
			gClean[idx] = val
			gImgRe[idx] = val
			gImgIm[idx] = 0.0
		}
	}
}

// buildWrappedPsf builds a 2D anisotropic Gaussian + directional motion blur kernel centered at (0,0).
func buildWrappedPsf(sigmaX, sigmaY float64, motionLen int) {
	for i := 0; i < Total; i++ {
		gPsfRe[i] = 0.0
		gPsfIm[i] = 0.0
	}
	var sum float64
	for dy := -5; dy <= 5; dy++ {
		for dx := -5; dx <= 5; dx++ {
			w := math.Exp(-0.5 * (float64(dx*dx)/(sigmaX*sigmaX) + float64(dy*dy)/(sigmaY*sigmaY)))
			if dy == 0 && dx >= -motionLen && dx <= motionLen {
				w += 0.35
			}
			wx := (dx + N) & (N - 1)
			wy := (dy + N) & (N - 1)
			gPsfRe[wy*N+wx] = float32(w)
			sum += w
		}
	}
	invSum := float32(1.0 / sum)
	for i := 0; i < Total; i++ {
		gPsfRe[i] *= invSum
	}
}

func computeMse(a *[Total]float32, b *[Total]float32) float64 {
	var acc float64
	for i := 0; i < Total; i++ {
		d := float64(a[i]) - float64(b[i])
		acc += d * d
	}
	return acc / float64(Total)
}

//go:wasmexport benchmark
func benchmark() uint64 {
	var h uint64 = 14695981039346656037
	var buf [4]byte

	for pass := 0; pass < 2; pass++ {
		synthesizeSharpImage(pass)
		buildWrappedPsf(1.6+0.3*float64(pass), 1.1, 2+pass)

		// Cross-check 1D row FFT accuracy on pass 0
		if pass == 0 {
			for x := 0; x < N; x++ {
				gRowTmp[x] = gClean[16*N+x]
			}
			for i := 0; i < 4*N; i++ {
				gTmpRe[i] = 0
				gTmpIm[i] = 0
			}
			copy(gTmpRe[:N], gRowTmp[:])
			initFftTables()
			fft1dRowsBatch4(&gTmpRe, &gTmpIm, 0, false)
			copy(gRowRe[:], gTmpRe[:N])
			copy(gRowIm[:], gTmpIm[:N])
			if Verify1DRowWithCmplx(&gRowTmp, &gRowRe, &gRowIm) > 0.05 {
				return 0xDEAD0001
			}
		}

		var spatialEnergy float64
		for i := 0; i < Total; i++ {
			spatialEnergy += float64(gImgRe[i]) * float64(gImgRe[i])
		}

		FFT2D(&gImgRe, &gImgIm, false)
		FFT2D(&gPsfRe, &gPsfIm, false)

		// Parseval theorem check: spatial energy == spectral energy / N^2
		var specEnergy float64
		for i := 0; i < Total; i++ {
			specEnergy += float64(gImgRe[i])*float64(gImgRe[i]) + float64(gImgIm[i])*float64(gImgIm[i])
		}
		specEnergy /= float64(Total)
		if math.Abs(spatialEnergy-specEnergy) > spatialEnergy*1e-4 {
			return 0xDEAD0002 | uint64(pass)
		}

		// Spectral convolution: Blur = FFT(Image) * FFT(PSF)
		ComplexMultiplyPlanes(&gImgRe, &gImgIm, &gPsfRe, &gPsfIm, &gBlurRe, &gBlurIm)
		FFT2D(&gBlurRe, &gBlurIm, true)

		// Add slight deterministic sensor noise in spatial domain
		rng := uint64(0x9e3779b97f4a7c15) ^ (uint64(pass) * uint64(0x517cc1b727220a95))
		for i := 0; i < Total; i++ {
			rng ^= rng << 13
			rng ^= rng >> 7
			rng ^= rng << 17
			noise := float32(int32(rng&0xFF)-128) * 0.015
			gBlurRe[i] += noise
			gBlurIm[i] = 0.0
		}
		mseBlurred := computeMse(&gClean, &gBlurRe)

		// Wiener deconvolution in frequency domain
		FFT2D(&gBlurRe, &gBlurIm, false)
		WienerDeconvolve(&gBlurRe, &gBlurIm, &gPsfRe, &gPsfIm, &gRestRe, &gRestIm, 0.0045)
		FFT2D(&gRestRe, &gRestIm, true)

		mseRestored := computeMse(&gClean, &gRestRe)
		if !(mseRestored < mseBlurred*0.75) {
			return 0xDEAD0003 | uint64(pass)
		}

		for i := 0; i < Total; i++ {
			v := gRestRe[i]
			if v < 0.0 {
				v = 0.0
			}
			if v > 255.0 {
				v = 255.0
			}
			q := uint32(math.Round(float64(v * 32.0)))
			binary.LittleEndian.PutUint32(buf[:], q)
			h = fnv1a64(h, uint64(binary.LittleEndian.Uint32(buf[:])))
		}
		h = fnv1a64(h, uint64(math.Round(mseBlurred*100.0)))
		h = fnv1a64(h, uint64(math.Round(mseRestored*100.0)))
	}

	return h
}

func main() {}
