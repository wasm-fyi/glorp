package main

// FirSymmetric128x4 implements a 4-channel 128-tap linear-phase symmetric FIR filter
// using a circular history buffer and folded 64-tap half-array symmetry:
//
//   y[n] = sum_{k=0..63} h[k] * (x[n - k] + x[n - (127 - k)])
//
// Processing 4 audio channels in `[4]float32` enables 4-wide SIMD128 multiply-accumulate.
type FirSymmetric128x4 struct {
	ring     [firTaps][4]float32
	halfTaps [firHalfTaps]float32
	head     int
}

func (f *FirSymmetric128x4) Reset() {
	for i := 0; i < firTaps; i++ {
		f.ring[i] = [4]float32{}
	}
	f.head = 0
}

func (f *FirSymmetric128x4) ProcessBlock(in [][4]float32, out [][4]float32) {
	const mask = firTaps - 1
	for n := 0; n < len(in); n++ {
		f.head = (f.head + firTaps - 1) & mask
		f.ring[f.head] = in[n]

		var acc0, acc1, acc2, acc3 float32
		h := f.head
		for k := 0; k < firHalfTaps; k++ {
			tap := f.halfTaps[k]
			iA := (h + k) & mask
			iB := (h + (firTaps - 1 - k)) & mask
			a := f.ring[iA]
			b := f.ring[iB]
			acc0 += tap * (a[0] + b[0])
			acc1 += tap * (a[1] + b[1])
			acc2 += tap * (a[2] + b[2])
			acc3 += tap * (a[3] + b[3])
		}
		out[n][0] = acc0
		out[n][1] = acc1
		out[n][2] = acc2
		out[n][3] = acc3
	}
}
