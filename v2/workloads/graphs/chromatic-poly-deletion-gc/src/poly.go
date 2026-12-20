package main

const maxVerts = 16

// Poly represents a polynomial c[0] + c[1]*k + ... + c[maxVerts]*k^maxVerts.
type Poly struct {
	deg int
	c   [maxVerts + 1]int64
}

func (p *Poly) setZero() {
	p.deg = 0
	for i := range p.c {
		p.c[i] = 0
	}
}

func (p *Poly) setOne() {
	p.setZero()
	p.c[0] = 1
}

func (p *Poly) setPowK(e int) {
	p.setZero()
	p.deg = e
	p.c[e] = 1
}

func (p *Poly) trimDeg() {
	p.deg = 0
	for i := maxVerts; i >= 0; i-- {
		if p.c[i] != 0 {
			p.deg = i
			return
		}
	}
}

func polySubInto(dst, a, b *Poly) {
	maxD := a.deg
	if b.deg > maxD {
		maxD = b.deg
	}
	for i := 0; i <= maxD; i++ {
		dst.c[i] = a.c[i] - b.c[i]
	}
	for i := maxD + 1; i <= maxVerts; i++ {
		dst.c[i] = 0
	}
	dst.trimDeg()
}

func polyAddInto(dst, a, b *Poly) {
	maxD := a.deg
	if b.deg > maxD {
		maxD = b.deg
	}
	for i := 0; i <= maxD; i++ {
		dst.c[i] = a.c[i] + b.c[i]
	}
	for i := maxD + 1; i <= maxVerts; i++ {
		dst.c[i] = 0
	}
	dst.trimDeg()
}

func polyMulInPlace(a *Poly, b *Poly) {
	var r Poly
	for i := 0; i <= a.deg; i++ {
		if a.c[i] == 0 {
			continue
		}
		for j := 0; j <= b.deg && i+j <= maxVerts; j++ {
			if b.c[j] == 0 {
				continue
			}
			r.c[i+j] += a.c[i] * b.c[j]
		}
	}
	r.trimDeg()
	*a = r
}

func polyMulLinearInPlace(a *Poly, c1 int64, c0 int64) {
	for i := a.deg; i >= 0; i-- {
		v := a.c[i]
		if v == 0 {
			continue
		}
		if i+1 <= maxVerts {
			a.c[i+1] += v * c1
		}
		a.c[i] = v * c0
	}
	a.trimDeg()
}

func polyMulPowKInPlace(a *Poly, e int) {
	if e <= 0 {
		return
	}
	for i := a.deg; i >= 0; i-- {
		if i+e <= maxVerts {
			a.c[i+e] = a.c[i]
		}
		a.c[i] = 0
	}
	a.trimDeg()
}

func polyDivKInPlace(a *Poly) {
	if a.deg == 0 {
		a.c[0] = 0
		return
	}
	for i := 1; i <= a.deg; i++ {
		a.c[i-1] = a.c[i]
	}
	a.c[a.deg] = 0
	a.deg--
}

func polyCompleteInto(dst *Poly, n int) {
	dst.setOne()
	for i := 0; i < n; i++ {
		polyMulLinearInPlace(dst, 1, -int64(i))
	}
}

func polyCycleInto(dst *Poly, n int) {
	dst.setOne()
	for i := 0; i < n; i++ {
		polyMulLinearInPlace(dst, 1, -1)
	}
	if n%2 == 0 {
		dst.c[1] += 1
		dst.c[0] -= 1
	} else {
		dst.c[1] -= 1
		dst.c[0] += 1
	}
	dst.trimDeg()
}

func polyEval(p *Poly, k int64) int64 {
	var acc int64
	for i := p.deg; i >= 0; i-- {
		acc = acc*k + p.c[i]
	}
	return acc
}
