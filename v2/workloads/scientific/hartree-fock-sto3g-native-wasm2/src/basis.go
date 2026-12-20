package main

import "math"

const (
	MaxAtoms = 8
	MaxBasis = 16
	MaxPrims = 3
)

type Vec3 struct {
	X, Y, Z float64
}

type Atom struct {
	Z   int
	Pos Vec3
}

type Molecule struct {
	NAtoms int
	NElec  int
	Atoms  [MaxAtoms]Atom
}

type Primitive struct {
	Alpha float64
	Coeff float64
	Norm  float64
}

// Contracted Gaussian-type orbital (CGTO) with Cartesian angular momentum (L, M, N)
type BasisFunc struct {
	AtomIdx int
	Center  Vec3
	L, M, N int
	NPrims  int
	Prims   [MaxPrims]Primitive
}

func doubleFactorial(n int) float64 {
	if n <= 1 {
		return 1.0
	}
	res := 1.0
	for k := n; k > 1; k -= 2 {
		res *= float64(k)
	}
	return res
}

// Normalization constant for a Cartesian Gaussian primitive x^l y^m z^n exp(-alpha r^2)
func primNorm(alpha float64, l, m, n int) float64 {
	ang := l + m + n
	pre := math.Pow(2.0*alpha/math.Pi, 0.75)
	num := math.Pow(4.0*alpha, 0.5*float64(ang))
	den := math.Sqrt(doubleFactorial(2*l-1) * doubleFactorial(2*m-1) * doubleFactorial(2*n-1))
	return pre * num / den
}

// STO-3G primitive exponents and contraction coefficients (Hehre, Stewart, Pople 1969, JCP 51, 2657)
// Scaled by zeta^2 from canonical Slater-type orbital 3-Gaussian fits.
type sto3gParams struct {
	exp1s   [3]float64
	coef1s  [3]float64
	exp2sp  [3]float64
	coef2s  [3]float64
	coef2p  [3]float64
	has2sp  bool
}

var sto3gTable = [10]sto3gParams{
	// 0: unused
	{},
	// 1: H (zeta_1s = 1.24)
	{
		exp1s:  [3]float64{3.42525091, 0.62391373, 0.16885540},
		coef1s: [3]float64{0.15432897, 0.53532814, 0.44463454},
		has2sp: false,
	},
	// 2: He (zeta_1s = 1.69)
	{
		exp1s:  [3]float64{6.36242139, 1.15892300, 0.31364979},
		coef1s: [3]float64{0.15432897, 0.53532814, 0.44463454},
		has2sp: false,
	},
	// 3: Li
	{
		exp1s:  [3]float64{16.1195750, 2.9362007, 0.7946505},
		coef1s: [3]float64{0.15432897, 0.53532814, 0.44463454},
		exp2sp: [3]float64{0.6362897, 0.1478601, 0.0480887},
		coef2s: [3]float64{-0.09996723, 0.39951283, 0.70011547},
		coef2p: [3]float64{0.15591627, 0.60768372, 0.39195739},
		has2sp: true,
	},
	// 4: Be
	{
		exp1s:  [3]float64{30.1678710, 5.4951153, 1.4871927},
		coef1s: [3]float64{0.15432897, 0.53532814, 0.44463454},
		exp2sp: [3]float64{1.3148331, 0.3055389, 0.0993707},
		coef2s: [3]float64{-0.09996723, 0.39951283, 0.70011547},
		coef2p: [3]float64{0.15591627, 0.60768372, 0.39195739},
		has2sp: true,
	},
	// 5: B
	{
		exp1s:  [3]float64{48.7911130, 8.8873622, 2.4052670},
		coef1s: [3]float64{0.15432897, 0.53532814, 0.44463454},
		exp2sp: [3]float64{2.2369561, 0.5198205, 0.1690618},
		coef2s: [3]float64{-0.09996723, 0.39951283, 0.70011547},
		coef2p: [3]float64{0.15591627, 0.60768372, 0.39195739},
		has2sp: true,
	},
	// 6: C
	{
		exp1s:  [3]float64{71.6168370, 13.0450960, 3.5305122},
		coef1s: [3]float64{0.15432897, 0.53532814, 0.44463454},
		exp2sp: [3]float64{2.9412494, 0.6834831, 0.2222899},
		coef2s: [3]float64{-0.09996723, 0.39951283, 0.70011547},
		coef2p: [3]float64{0.15591627, 0.60768372, 0.39195739},
		has2sp: true,
	},
	// 7: N
	{
		exp1s:  [3]float64{99.1061690, 18.0523120, 4.8856602},
		coef1s: [3]float64{0.15432897, 0.53532814, 0.44463454},
		exp2sp: [3]float64{3.7804559, 0.8784966, 0.2857144},
		coef2s: [3]float64{-0.09996723, 0.39951283, 0.70011547},
		coef2p: [3]float64{0.15591627, 0.60768372, 0.39195739},
		has2sp: true,
	},
	// 8: O
	{
		exp1s:  [3]float64{130.7093200, 23.8088610, 6.4436083},
		coef1s: [3]float64{0.15432897, 0.53532814, 0.44463454},
		exp2sp: [3]float64{5.0331513, 1.1695961, 0.3803890},
		coef2s: [3]float64{-0.09996723, 0.39951283, 0.70011547},
		coef2p: [3]float64{0.15591627, 0.60768372, 0.39195739},
		has2sp: true,
	},
	// 9: F
	{
		exp1s:  [3]float64{166.6791300, 30.3608120, 8.2168207},
		coef1s: [3]float64{0.15432897, 0.53532814, 0.44463454},
		exp2sp: [3]float64{6.4648032, 1.5022812, 0.4885885},
		coef2s: [3]float64{-0.09996723, 0.39951283, 0.70011547},
		coef2p: [3]float64{0.15591627, 0.60768372, 0.39195739},
		has2sp: true,
	},
}

func makeCGTO(atomIdx int, center Vec3, l, m, n int, exps, coefs [3]float64) BasisFunc {
	var bf BasisFunc
	bf.AtomIdx = atomIdx
	bf.Center = center
	bf.L = l
	bf.M = m
	bf.N = n
	bf.NPrims = 3
	for i := 0; i < 3; i++ {
		bf.Prims[i] = Primitive{
			Alpha: exps[i],
			Coeff: coefs[i],
			Norm:  primNorm(exps[i], l, m, n),
		}
	}
	return bf
}

// Build STO-3G basis functions for a molecule into static buffer.
func buildBasis(mol *Molecule, basis *[MaxBasis]BasisFunc) int {
	nBasis := 0
	for a := 0; a < mol.NAtoms; a++ {
		atom := mol.Atoms[a]
		p := sto3gTable[atom.Z]
		// 1s shell
		basis[nBasis] = makeCGTO(a, atom.Pos, 0, 0, 0, p.exp1s, p.coef1s)
		nBasis++
		if p.has2sp {
			// 2s shell
			basis[nBasis] = makeCGTO(a, atom.Pos, 0, 0, 0, p.exp2sp, p.coef2s)
			nBasis++
			// 2px, 2py, 2pz shells
			basis[nBasis] = makeCGTO(a, atom.Pos, 1, 0, 0, p.exp2sp, p.coef2p)
			nBasis++
			basis[nBasis] = makeCGTO(a, atom.Pos, 0, 1, 0, p.exp2sp, p.coef2p)
			nBasis++
			basis[nBasis] = makeCGTO(a, atom.Pos, 0, 0, 1, p.exp2sp, p.coef2p)
			nBasis++
		}
	}
	return nBasis
}
