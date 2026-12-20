package main

import "math"

var (
	gMatA [MaxN * MaxN]float64
	gMatB [MaxN * MaxN]float64
	gMatC [MaxN * MaxN]float64
	gMatX [MaxN * MaxN]float64
)

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func randRange(state *uint64) float64 {
	bits := splitmix64(state) >> 11
	return float64(bits)*(1.0/9007199254740992.0) - 0.5
}

func fnv1a64U64(h, v uint64) uint64 {
	for s := uint(0); s < 64; s += 8 {
		h ^= (v >> s) & 0xff
		h *= 1099511628211
	}
	return h
}

func buildNonsymmetricSpectrum(dst []float64, n int, shift float64, rng *uint64) {
	for i := 0; i < n; i++ {
		for j := 0; j < n; j++ {
			dst[i*n+j] = randRange(rng) * 0.45
		}
		dst[i*n+i] += shift + 0.15*float64(i%5)
		// Inject skew-symmetric coupling to force complex-conjugate 2x2 Schur blocks
		if i+1 < n && (i&1) == 0 {
			dst[i*n+(i+1)] += 1.8
			dst[(i+1)*n+i] -= 1.8
		}
	}
}

func verifyGolden() uint64 {
	var rng uint64 = 0x3141592653589793
	m, n := 6, 5
	a := gMatA[:m*m]
	b := gMatB[:n*n]
	c := gMatC[:m*n]
	x := gMatX[:m*n]

	buildNonsymmetricSpectrum(a, m, 3.0, &rng)
	buildNonsymmetricSpectrum(b, n, 2.5, &rng)
	for i := 0; i < m*n; i++ {
		c[i] = randRange(&rng) * 4.0
	}

	if !solveSylvester(a, b, c, x, m, n) {
		panic("golden solve failed")
	}
	rel := sylvesterResidual(a, b, c, x, m, n)
	if rel > 1e-10 {
		panic("golden residual too high")
	}

	h := uint64(14695981039346656037)
	for i := 0; i < m*n; i++ {
		h = fnv1a64U64(h, uint64(int64(math.Round(x[i]*65536.0))))
	}
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	h := verifyGolden()
	var rng uint64 = 0x2718281828459045

	cases := [4][2]int{
		{12, 10},
		{16, 14},
		{20, 16},
		{24, 20},
	}

	for _, cs := range cases {
		m, n := cs[0], cs[1]
		a := gMatA[:m*m]
		b := gMatB[:n*n]
		c := gMatC[:m*n]
		x := gMatX[:m*n]

		buildNonsymmetricSpectrum(a, m, 4.0, &rng)
		buildNonsymmetricSpectrum(b, n, 3.5, &rng)
		for i := 0; i < m*n; i++ {
			c[i] = randRange(&rng) * 6.0
		}

		if !solveSylvester(a, b, c, x, m, n) {
			panic("sylvester solve failed")
		}
		rel := sylvesterResidual(a, b, c, x, m, n)
		if rel > 1e-9 {
			panic("sylvester residual too high")
		}

		for i := 0; i < m*n; i += 3 {
			h = fnv1a64U64(h, uint64(int64(math.Round(x[i]*4096.0))))
		}
		h = fnv1a64U64(h, uint64(int64(math.Round(rel*1e12))))
	}

	return h
}

func main() {}
