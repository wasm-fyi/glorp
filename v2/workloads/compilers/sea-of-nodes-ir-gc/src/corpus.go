package main

var gPool [20]int32

func buildLoopHoistGvnCase(g *Graph) {
	g.Reset()
	start := g.New0(NStart, 0, 0)
	g.StartID = start

	nParam := g.New0(NParam, 0, 0)
	xParam := g.New0(NParam, 1, 0)
	yParam := g.New0(NParam, 2, 0)

	c0 := g.New0(NConst, 0, 0)
	c1 := g.New0(NConst, 1, 0)
	c3 := g.New0(NConst, 3, 0)
	c7 := g.New0(NConst, 7, 0)
	c8 := g.New0(NConst, 8, 0)

	loop := g.New2(NLoop, 0, 0, start, -1)
	iPhi := g.New3(NPhi, 0, 0, loop, c0, -1)
	accPhi := g.New3(NPhi, 0, 0, loop, c0, -1)

	cond := g.New3(NCmpLT, 0, 0, -1, iPhi, nParam)
	ifN := g.New2(NIf, 0, 0, loop, cond)
	tProj := g.New1(NIfTrue, 0, 0, ifN)
	fProj := g.New1(NIfFalse, 0, 0, ifN)

	mul1 := g.New3(NMul, 0, 0, -1, xParam, c7)
	mul2 := g.New3(NMul, 0, 0, -1, yParam, c3)
	inv1 := g.New3(NAdd, 0, 0, -1, mul1, mul2)

	mul1Dup := g.New3(NMul, 0, 0, -1, c7, xParam)
	mul2Dup := g.New3(NMul, 0, 0, -1, c3, yParam)
	inv2 := g.New3(NAdd, 0, 0, -1, mul2Dup, mul1Dup)

	num := g.New3(NAdd, 0, 0, -1, iPhi, inv1)
	dm := g.New3(NDivMod, 0, 0, -1, num, c7)
	quot := g.New1(NProj, 0, 0, dm)
	rem := g.New1(NProj, 0, 1, dm)

	scaled := g.New3(NMul, 0, 0, -1, iPhi, c8)
	delta := g.New3(NAdd, 0, 0, -1, scaled, inv2)
	delta2 := g.New3(NXor, 0, 0, -1, delta, quot)
	delta3 := g.New3(NAdd, 0, 0, -1, delta2, rem)
	accZero := g.New3(NAdd, 0, 0, -1, accPhi, c0)
	nextAcc := g.New3(NAdd, 0, 0, -1, accZero, delta3)
	nextI := g.New3(NAdd, 0, 0, -1, iPhi, c1)

	g.SetInput(loop, 1, tProj)
	g.SetInput(iPhi, 2, nextI)
	g.SetInput(accPhi, 2, nextAcc)

	ret := g.New2(NReturn, 0, 0, fProj, accPhi)
	g.RetID = ret
}

func buildDiamondConstFoldCase(g *Graph, constBranch int64) {
	g.Reset()
	start := g.New0(NStart, 0, 0)
	g.StartID = start

	a := g.New0(NParam, 0, 0)
	b := g.New0(NParam, 1, 0)
	c2 := g.New0(NConst, 2, 0)
	c5 := g.New0(NConst, 5, 0)
	c9 := g.New0(NConst, 9, 0)
	cFlag := g.New0(NConst, constBranch, 0)

	mulFlag := g.New3(NMul, 0, 0, -1, cFlag, c2)
	statCmp := g.New3(NCmpLT, 0, 0, -1, mulFlag, c5)
	if1 := g.New2(NIf, 0, 0, start, statCmp)
	t1 := g.New1(NIfTrue, 0, 0, if1)
	f1 := g.New1(NIfFalse, 0, 0, if1)

	tVal1 := g.New3(NAdd, 0, 0, -1, a, c5)
	tVal2 := g.New3(NAdd, 0, 0, -1, tVal1, c9)
	tVal3 := g.New3(NMul, 0, 0, -1, tVal2, b)

	selfSub := g.New3(NSub, 0, 0, -1, a, a)
	c999 := g.New0(NConst, 999, 0)
	fVal := g.New3(NAdd, 0, 0, -1, selfSub, c999)

	reg := g.New2(NRegion, 0, 0, t1, f1)
	phi := g.New3(NPhi, 0, 0, reg, tVal3, fVal)

	dynCond := g.New3(NCmpLT, 0, 0, -1, a, b)
	if2 := g.New2(NIf, 0, 0, reg, dynCond)
	t2 := g.New1(NIfTrue, 0, 0, if2)
	f2 := g.New1(NIfFalse, 0, 0, if2)

	coldMul := g.New3(NMul, 0, 0, -1, phi, c9)
	coldXor := g.New3(NXor, 0, 0, -1, coldMul, a)
	reg2 := g.New2(NRegion, 0, 0, t2, f2)
	phi2 := g.New3(NPhi, 0, 0, reg2, coldXor, phi)

	ret := g.New2(NReturn, 0, 0, reg2, phi2)
	g.RetID = ret
}

func nextRng(seed *uint64) uint64 {
	*seed += 0x9e3779b97f4a7c15
	z := *seed
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func buildProceduralSoN(g *Graph, seed uint64) {
	g.Reset()
	start := g.New0(NStart, 0, 0)
	g.StartID = start

	p0 := g.New0(NParam, 0, 0)
	p1 := g.New0(NParam, 1, 0)
	p2 := g.New0(NParam, 2, 0)
	c0 := g.New0(NConst, 0, 0)
	c1 := g.New0(NConst, 1, 0)
	c4 := g.New0(NConst, 4, 0)
	cLim := g.New0(NConst, 10, 0)

	loop := g.New2(NLoop, 0, 0, start, -1)
	iPhi := g.New3(NPhi, 0, 0, loop, c0, -1)
	sPhi := g.New3(NPhi, 0, 0, loop, p0, -1)

	cond := g.New3(NCmpLT, 0, 0, -1, iPhi, cLim)
	ifL := g.New2(NIf, 0, 0, loop, cond)
	tL := g.New1(NIfTrue, 0, 0, ifL)
	fL := g.New1(NIfFalse, 0, 0, ifL)

	poolLen := 0
	gPool[poolLen] = p0; poolLen++
	gPool[poolLen] = p1; poolLen++
	gPool[poolLen] = p2; poolLen++
	gPool[poolLen] = iPhi; poolLen++
	gPool[poolLen] = sPhi; poolLen++
	gPool[poolLen] = c1; poolLen++
	gPool[poolLen] = c4; poolLen++

	ops := [5]NodeKind{NAdd, NSub, NMul, NXor, NAnd}
	for k := 0; k < 8; k++ {
		op := ops[nextRng(&seed)%5]
		a := gPool[nextRng(&seed)%uint64(poolLen)]
		b := gPool[nextRng(&seed)%uint64(poolLen)]
		if op == NMul && (k&1) == 1 {
			b = c4
		}
		n := g.New3(op, 0, 0, -1, a, b)
		if poolLen < 20 {
			gPool[poolLen] = n
			poolLen++
		}
		if k == 3 && poolLen+2 <= 20 {
			gPool[poolLen] = g.New3(NAdd, 0, 0, -1, p2, p1)
			poolLen++
			gPool[poolLen] = g.New3(NAdd, 0, 0, -1, p1, p2)
			poolLen++
		}
	}

	bCmp := g.New3(NCmpEQ, 0, 0, -1, g.New3(NAnd, 0, 0, -1, iPhi, c1), c0)
	ifB := g.New2(NIf, 0, 0, tL, bCmp)
	tB := g.New1(NIfTrue, 0, 0, ifB)
	fB := g.New1(NIfFalse, 0, 0, ifB)

	tVal := g.New3(NAdd, 0, 0, -1, sPhi, gPool[poolLen-1])
	fVal := g.New3(NXor, 0, 0, -1, sPhi, gPool[poolLen-2])
	regB := g.New2(NRegion, 0, 0, tB, fB)
	nextS := g.New3(NPhi, 0, 0, regB, tVal, fVal)
	nextI := g.New3(NAdd, 0, 0, -1, iPhi, c1)

	g.SetInput(loop, 1, regB)
	g.SetInput(iPhi, 2, nextI)
	g.SetInput(sPhi, 2, nextS)

	ret := g.New2(NReturn, 0, 0, fL, sPhi)
	g.RetID = ret
}
