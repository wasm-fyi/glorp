package main

var gVM DatalogVM

func mix64(h, v uint64) uint64 {
	h ^= v
	h *= 1099511628211
	return h
}

//go:wasmexport benchmark
func benchmark() uint64 {
	acc := uint64(14695981039346656037)

	h1, ok1 := runSuiteSameGeneration(&gVM)
	if !ok1 {
		return 0xDEAD0001
	}
	acc = mix64(acc, h1)

	h2, ok2 := runSuiteStratifiedNegation(&gVM)
	if !ok2 {
		return 0xDEAD0002
	}
	acc = mix64(acc, h2)

	h3, ok3 := runSuitePointsToDatalog(&gVM)
	if !ok3 {
		return 0xDEAD0003
	}
	acc = mix64(acc, h3)

	h4, ok4 := runSuiteTriangles(&gVM)
	if !ok4 {
		return 0xDEAD0004
	}
	acc = mix64(acc, h4)

	// Verify unstratifiable negative recursion is rejected by Tarjan stratification
	gVM.Reset()
	p := gVM.AddRel(1)
	q := gVM.AddRel(1)
	gVM.AddFact1(q, 1)
	var badRule Rule
	badRule.Head = Atom1(p, V(0))
	badRule.AddPos(Atom1(q, V(0)))
	badRule.AddNeg(NegAtom1(p, V(0)))
	gVM.AddRule(badRule)
	if gVM.Solve() {
		return 0xDEAD0005
	}

	return acc
}

func main() {}
