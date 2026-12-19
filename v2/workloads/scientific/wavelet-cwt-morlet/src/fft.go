package main

import (
	"math"
	"math/bits"
)

func (ws *CWTWorkspace) initFFT() {
	for i := 0; i < SigN; i++ {
		rev := bits.Reverse16(uint16(i)) >> (16 - LogSigN)
		ws.BitRev[i] = rev
		ang := -2.0 * math.Pi * float64(i) / float64(SigN)
		ws.TwCos[i] = math.Cos(ang)
		ws.TwSin[i] = math.Sin(ang)
	}
}

func (ws *CWTWorkspace) fft(re, im *[SigN]float64, inverse bool) {
	for i := 0; i < SigN; i++ {
		j := int(ws.BitRev[i])
		if i < j {
			re[i], re[j] = re[j], re[i]
			im[i], im[j] = im[j], im[i]
		}
	}

	sign := 1.0
	if inverse {
		sign = -1.0
	}

	for length := 2; length <= SigN; length <<= 1 {
		half := length >> 1
		step := SigN / length
		for start := 0; start < SigN; start += length {
			for k := 0; k < half; k++ {
				twIdx := k * step
				wr := ws.TwCos[twIdx]
				wi := ws.TwSin[twIdx] * sign

				i0 := start + k
				i1 := i0 + half

				vr := re[i1]
				vi := im[i1]
				tr := wr*vr - wi*vi
				ti := wr*vi + wi*vr

				ur := re[i0]
				ui := im[i0]
				re[i0] = ur + tr
				im[i0] = ui + ti
				re[i1] = ur - tr
				im[i1] = ui - ti
			}
		}
	}

	if inverse {
		invN := 1.0 / float64(SigN)
		for i := 0; i < SigN; i++ {
			re[i] *= invN
			im[i] *= invN
		}
	}
}
