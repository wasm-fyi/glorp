package main

import "math"

const (
	N     = 64
	LOG2N = 6
)

var (
	hann1D   [N]float32
	bitRev   [N]int
	twCos    [N / 2]float32
	twSin    [N / 2]float32
	fftReady bool
)

func initFFT() {
	if fftReady {
		return
	}
	for i := 0; i < N; i++ {
		hann1D[i] = float32(0.5 * (1.0 - math.Cos(2.0*math.Pi*float64(i)/float64(N-1))))
		rev := 0
		x := i
		for b := 0; b < LOG2N; b++ {
			rev = (rev << 1) | (x & 1)
			x >>= 1
		}
		bitRev[i] = rev
	}
	for k := 0; k < N/2; k++ {
		ang := -2.0 * math.Pi * float64(k) / float64(N)
		twCos[k] = float32(math.Cos(ang))
		twSin[k] = float32(math.Sin(ang))
	}
	fftReady = true
}

func fft1D(re *[N]float32, im *[N]float32, inverse bool) {
	// Bit-reversal permutation
	for i := 0; i < N; i++ {
		j := bitRev[i]
		if i < j {
			re[i], re[j] = re[j], re[i]
			im[i], im[j] = im[j], im[i]
		}
	}

	invSign := float32(1.0)
	if inverse {
		invSign = -1.0
	}

	for size := 2; size <= N; size <<= 1 {
		half := size >> 1
		step := N / size
		for start := 0; start < N; start += size {
			for k := 0; k < half; k++ {
				twIdx := k * step
				wr := twCos[twIdx]
				wi := twSin[twIdx] * invSign

				i0 := start + k
				i1 := i0 + half

				xr := re[i1]*wr - im[i1]*wi
				xi := re[i1]*wi + im[i1]*wr

				re[i1] = re[i0] - xr
				im[i1] = im[i0] - xi
				re[i0] += xr
				im[i0] += xi
			}
		}
	}

	if inverse {
		invN := float32(1.0 / float64(N))
		for i := 0; i < N; i++ {
			re[i] *= invN
			im[i] *= invN
		}
	}
}

func transpose2D(re *[N][N]float32, im *[N][N]float32) {
	for y := 0; y < N; y++ {
		for x := y + 1; x < N; x++ {
			re[y][x], re[x][y] = re[x][y], re[y][x]
			im[y][x], im[x][y] = im[x][y], im[y][x]
		}
	}
}

func fft2D(re *[N][N]float32, im *[N][N]float32, inverse bool) {
	for y := 0; y < N; y++ {
		fft1D(&re[y], &im[y], inverse)
	}
	transpose2D(re, im)
	for x := 0; x < N; x++ {
		fft1D(&re[x], &im[x], inverse)
	}
	transpose2D(re, im)
}
