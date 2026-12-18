package main

// Suite 1: Ancestor & Non-linear Same-Generation (sg) over a 45-node DAG/tree
func runSuiteSameGeneration(vm *DatalogVM) (uint64, bool) {
	vm.Reset()
	node := vm.AddRel(1)
	parent := vm.AddRel(2)
	anc := vm.AddRel(2)
	sg := vm.AddRel(2)

	const N = 45
	for i := int32(0); i < N; i++ {
		vm.AddFact1(node, i)
	}
	for i := int32(1); i < N; i++ {
		vm.AddFact2(parent, (i-1)/2, i)
		if i > 6 && i%7 == 0 {
			vm.AddFact2(parent, (i-2)/3, i)
		}
	}

	var r1 Rule
	r1.Head = Atom2(anc, V(0), V(1))
	r1.AddPos(Atom2(parent, V(0), V(1)))
	vm.AddRule(r1)

	var r2 Rule
	r2.Head = Atom2(anc, V(0), V(2))
	r2.AddPos(Atom2(parent, V(0), V(1)))
	r2.AddPos(Atom2(anc, V(1), V(2)))
	vm.AddRule(r2)

	var r3 Rule
	r3.Head = Atom2(sg, V(0), V(0))
	r3.AddPos(Atom1(node, V(0)))
	vm.AddRule(r3)

	var r4 Rule
	r4.Head = Atom2(sg, V(0), V(1))
	r4.AddPos(Atom2(parent, V(2), V(0)))
	r4.AddPos(Atom2(sg, V(2), V(3)))
	r4.AddPos(Atom2(parent, V(3), V(1)))
	r4.AddCmp(CmpNeq, V(0), V(1))
	vm.AddRule(r4)

	if !vm.Solve() {
		return 0, false
	}
	if vm.Rels[anc].Full.count < 150 || vm.Rels[sg].Full.count < 150 {
		return 0, false
	}
	h := hashVMStats(vm)
	h = hashRel(h, &vm.Rels[anc])
	h = hashRel(h, &vm.Rels[sg])
	return h, true
}

// Suite 2: Multi-stratum Stratified Negation (reach, has_out, sink, trap, safe, unreach)
func runSuiteStratifiedNegation(vm *DatalogVM) (uint64, bool) {
	vm.Reset()
	node := vm.AddRel(1)
	edge := vm.AddRel(2)
	reach := vm.AddRel(2)
	hasOut := vm.AddRel(1)
	sink := vm.AddRel(1)
	trap := vm.AddRel(1)
	safe := vm.AddRel(1)
	unreach := vm.AddRel(1)

	const N = 64
	for i := int32(0); i < N; i++ {
		vm.AddFact1(node, i)
	}
	for i := int32(0); i < 56; i++ {
		if i%9 != 8 {
			vm.AddFact2(edge, i, i+1)
		}
		if i+4 < 56 && i%5 == 0 {
			vm.AddFact2(edge, i, i+4)
		}
	}
	for i := int32(56); i < N-1; i++ {
		vm.AddFact2(edge, i, i+1)
	}

	var r1 Rule
	r1.Head = Atom2(reach, V(0), V(1))
	r1.AddPos(Atom2(edge, V(0), V(1)))
	vm.AddRule(r1)

	var r2 Rule
	r2.Head = Atom2(reach, V(0), V(2))
	r2.AddPos(Atom2(edge, V(0), V(1)))
	r2.AddPos(Atom2(reach, V(1), V(2)))
	vm.AddRule(r2)

	var r3 Rule
	r3.Head = Atom1(hasOut, V(0))
	r3.AddPos(Atom2(edge, V(0), V(1)))
	vm.AddRule(r3)

	var r4 Rule
	r4.Head = Atom1(sink, V(0))
	r4.AddPos(Atom1(node, V(0)))
	r4.AddNeg(NegAtom1(hasOut, V(0)))
	vm.AddRule(r4)

	var r5 Rule
	r5.Head = Atom1(trap, V(0))
	r5.AddPos(Atom2(edge, V(0), V(1)))
	r5.AddPos(Atom1(sink, V(1)))
	vm.AddRule(r5)

	var r6 Rule
	r6.Head = Atom1(safe, V(0))
	r6.AddPos(Atom1(node, V(0)))
	r6.AddPos(Atom2(reach, C(0), V(0)))
	r6.AddNeg(NegAtom1(trap, V(0)))
	vm.AddRule(r6)

	var r7 Rule
	r7.Head = Atom1(unreach, V(0))
	r7.AddPos(Atom1(node, V(0)))
	r7.AddNeg(NegAtom2(reach, C(0), V(0)))
	vm.AddRule(r7)

	if !vm.Solve() {
		return 0, false
	}
	if vm.Rels[unreach].Full.count < 9 || vm.Rels[safe].Full.count == 0 || vm.Rels[sink].Full.count == 0 {
		return 0, false
	}
	h := hashVMStats(vm)
	h = hashRel(h, &vm.Rels[reach])
	h = hashRel(h, &vm.Rels[safe])
	h = hashRel(h, &vm.Rels[unreach])
	h = hashRel(h, &vm.Rels[trap])
	return h, true
}

func nextRngStep(rng *uint32, mod int32) int32 {
	*rng ^= *rng << 13
	*rng ^= *rng >> 17
	*rng ^= *rng << 5
	return int32(*rng % uint32(mod))
}

// Suite 3: Andersen Points-To + Stratified Taint Analysis in Datalog
func runSuitePointsToDatalog(vm *DatalogVM) (uint64, bool) {
	vm.Reset()
	addr := vm.AddRel(2)
	assign := vm.AddRel(2)
	load := vm.AddRel(2)
	store := vm.AddRel(2)
	pts := vm.AddRel(2)
	source := vm.AddRel(1)
	sanitized := vm.AddRel(1)
	tainted := vm.AddRel(1)

	rng := uint32(0x13579BDF)
	for i := int32(0); i < 36; i++ {
		vm.AddFact2(addr, i, i%18)
	}
	for i := int32(0); i < 70; i++ {
		a := nextRngStep(&rng, 60)
		b := nextRngStep(&rng, 60)
		if a != b {
			vm.AddFact2(assign, a, b)
		}
	}
	for i := int32(0); i < 24; i++ {
		vm.AddFact2(load, nextRngStep(&rng, 60), nextRngStep(&rng, 60))
		vm.AddFact2(store, nextRngStep(&rng, 18), nextRngStep(&rng, 60))
	}
	for o := int32(0); o < 6; o++ {
		vm.AddFact1(source, o*3)
	}
	vm.AddFact1(sanitized, 0)
	vm.AddFact1(sanitized, 9)

	var r1 Rule
	r1.Head = Atom2(pts, V(0), V(1))
	r1.AddPos(Atom2(addr, V(0), V(1)))
	vm.AddRule(r1)

	var r2 Rule
	r2.Head = Atom2(pts, V(0), V(2))
	r2.AddPos(Atom2(assign, V(0), V(1)))
	r2.AddPos(Atom2(pts, V(1), V(2)))
	vm.AddRule(r2)

	var r3 Rule
	r3.Head = Atom2(pts, V(0), V(4))
	r3.AddPos(Atom2(load, V(0), V(1)))
	r3.AddPos(Atom2(pts, V(1), V(2)))
	r3.AddPos(Atom2(store, V(2), V(3)))
	r3.AddPos(Atom2(pts, V(3), V(4)))
	vm.AddRule(r3)

	var r4 Rule
	r4.Head = Atom1(tainted, V(0))
	r4.AddPos(Atom2(pts, V(0), V(1)))
	r4.AddPos(Atom1(source, V(1)))
	r4.AddNeg(NegAtom1(sanitized, V(1)))
	vm.AddRule(r4)

	if !vm.Solve() {
		return 0, false
	}
	if vm.Rels[pts].Full.count < 100 || vm.Rels[tainted].Full.count == 0 {
		return 0, false
	}
	h := hashVMStats(vm)
	h = hashRel(h, &vm.Rels[pts])
	h = hashRel(h, &vm.Rels[tainted])
	return h, true
}

// Suite 4: Triangle counting with ordering inequalities (A < B, B < C)
func runSuiteTriangles(vm *DatalogVM) (uint64, bool) {
	vm.Reset()
	edge := vm.AddRel(2)
	tri := vm.AddRel(3)

	const Vtx = 40
	for a := int32(0); a < Vtx; a++ {
		for b := a + 1; b < Vtx; b++ {
			if ((a*7 + b*13) % 5) < 2 {
				vm.AddFact2(edge, a, b)
				vm.AddFact2(edge, b, a)
			}
		}
	}

	var r1 Rule
	r1.Head = Atom3(tri, V(0), V(1), V(2))
	r1.AddPos(Atom2(edge, V(0), V(1)))
	r1.AddPos(Atom2(edge, V(1), V(2)))
	r1.AddPos(Atom2(edge, V(0), V(2)))
	r1.AddCmp(CmpLt, V(0), V(1))
	r1.AddCmp(CmpLt, V(1), V(2))
	vm.AddRule(r1)

	if !vm.Solve() {
		return 0, false
	}
	if vm.Rels[tri].Full.count < 100 {
		return 0, false
	}
	h := hashVMStats(vm)
	h = hashRel(h, &vm.Rels[tri])
	return h, true
}

func hashVMStats(vm *DatalogVM) uint64 {
	h := uint64(14695981039346656037)
	h = mix64(h, vm.Iterations)
	h = mix64(h, vm.JoinProbes)
	h = mix64(h, vm.Insertions)
	return h
}

func hashRel(h uint64, rel *Relation) uint64 {
	h = mix64(h, uint64(rel.Full.count))
	var it BTreeIter
	var zero [MaxArity]int32
	it.Init(&rel.Full, zero, 0)
	for {
		t, ok := it.Next()
		if !ok {
			break
		}
		for i := 0; i < rel.Arity; i++ {
			h = mix64(h, uint64(uint32(t.Cols[i])))
		}
	}
	return h
}
