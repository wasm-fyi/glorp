package main

type Relation struct {
	ID     int
	Arity  int
	HasRev bool
	Full   BTree
	RevIdx BTree
	Delta  BTree
	Next   BTree
}

type DatalogVM struct {
	Pool       BTreePool
	Rels       [MaxRels]Relation
	NumRels    int
	Rules      [MaxRules]Rule
	NumRules   int
	Tarjan     tarjanState
	Plan       StrataPlan
	Iterations uint64
	JoinProbes uint64
	Insertions uint64
}

func (vm *DatalogVM) Reset() {
	vm.Pool.Reset()
	vm.NumRels = 0
	vm.NumRules = 0
	vm.Iterations = 0
	vm.JoinProbes = 0
	vm.Insertions = 0
}

func (vm *DatalogVM) AddRel(arity int) int {
	id := vm.NumRels
	vm.NumRels++
	rel := &vm.Rels[id]
	rel.ID = id
	rel.Arity = arity
	rel.HasRev = arity >= 2
	rel.Full.pool = &vm.Pool
	rel.Full.arity = arity
	rel.Full.root = -1
	rel.Full.count = 0
	rel.RevIdx.pool = &vm.Pool
	rel.RevIdx.arity = arity
	rel.RevIdx.root = -1
	rel.RevIdx.count = 0
	rel.Delta.pool = &vm.Pool
	rel.Delta.arity = arity
	rel.Delta.root = -1
	rel.Delta.count = 0
	rel.Next.pool = &vm.Pool
	rel.Next.arity = arity
	rel.Next.root = -1
	rel.Next.count = 0
	return id
}

func (vm *DatalogVM) AddFact1(relID int, c0 int32) {
	var t Tuple
	t.Cols[0] = c0
	vm.Rels[relID].Full.Insert(t)
}

func (vm *DatalogVM) AddFact2(relID int, c0, c1 int32) {
	var t Tuple
	t.Cols[0] = c0
	t.Cols[1] = c1
	rel := &vm.Rels[relID]
	if rel.Full.Insert(t) && rel.HasRev {
		rev := t
		rev.Cols[0], rev.Cols[1] = c1, c0
		rel.RevIdx.Insert(rev)
	}
}

func (vm *DatalogVM) AddRule(r Rule) {
	vm.Rules[vm.NumRules] = r
	vm.NumRules++
}

func resolveTerm(t Term, env *[MaxVars]int32, bound *[MaxVars]bool) (int32, bool) {
	if !t.IsVar {
		return t.Val, true
	}
	if bound[t.Val] {
		return env[t.Val], true
	}
	return 0, false
}

func checkConstraints(cs *[MaxConstraints]Constraint, numCs int, env *[MaxVars]int32, bound *[MaxVars]bool) bool {
	for i := 0; i < numCs; i++ {
		c := cs[i]
		lv, lok := resolveTerm(c.LHS, env, bound)
		rv, rok := resolveTerm(c.RHS, env, bound)
		if !lok || !rok {
			return false
		}
		switch c.Kind {
		case CmpNeq:
			if lv == rv {
				return false
			}
		case CmpLt:
			if !(lv < rv) {
				return false
			}
		case CmpLe:
			if !(lv <= rv) {
				return false
			}
		case CmpEq:
			if lv != rv {
				return false
			}
		}
	}
	return true
}

func (vm *DatalogVM) checkNegated(neg Atom, env *[MaxVars]int32, bound *[MaxVars]bool) bool {
	rel := &vm.Rels[neg.RelID]
	var t Tuple
	allBound := true
	prefixLen := 0
	for i := 0; i < neg.Arity; i++ {
		v, ok := resolveTerm(neg.Terms[i], env, bound)
		if ok {
			t.Cols[i] = v
			if allBound && i == prefixLen {
				prefixLen++
			}
		} else {
			allBound = false
		}
	}
	if allBound {
		return !rel.Full.Contains(t)
	}
	var it BTreeIter
	it.Init(&rel.Full, t.Cols, prefixLen)
	for {
		cand, ok := it.Next()
		if !ok {
			break
		}
		matched := true
		for i := 0; i < neg.Arity; i++ {
			if v, ok := resolveTerm(neg.Terms[i], env, bound); ok && cand.Cols[i] != v {
				matched = false
				break
			}
		}
		if matched {
			return false
		}
	}
	return true
}

func (vm *DatalogVM) evalJoin(r *Rule, deltaAtomIdx int, atomPos int, env *[MaxVars]int32, bound *[MaxVars]bool) {
	if atomPos == r.NumPos {
		if !checkConstraints(&r.Constraints, r.NumConstraints, env, bound) {
			return
		}
		for i := 0; i < r.NumNeg; i++ {
			if !vm.checkNegated(r.NegBody[i], env, bound) {
				return
			}
		}
		var ht Tuple
		for i := 0; i < r.Head.Arity; i++ {
			v, ok := resolveTerm(r.Head.Terms[i], env, bound)
			if !ok {
				return
			}
			ht.Cols[i] = v
		}
		headRel := &vm.Rels[r.Head.RelID]
		if !headRel.Full.Contains(ht) {
			if headRel.Next.Insert(ht) {
				vm.Insertions++
			}
		}
		return
	}

	atom := r.PosBody[atomPos]
	rel := &vm.Rels[atom.RelID]
	useDelta := (atomPos == deltaAtomIdx)

	var prefix [MaxArity]int32
	prefixLen := 0
	for i := 0; i < atom.Arity; i++ {
		if v, ok := resolveTerm(atom.Terms[i], env, bound); ok {
			prefix[i] = v
			if i == prefixLen {
				prefixLen++
			}
		}
	}

	tree := &rel.Full
	useRev := false
	if useDelta {
		tree = &rel.Delta
	} else if prefixLen == 0 && rel.HasRev && atom.Arity >= 2 {
		if v1, ok := resolveTerm(atom.Terms[1], env, bound); ok {
			tree = &rel.RevIdx
			prefix[0] = v1
			prefixLen = 1
			useRev = true
		}
	}

	var it BTreeIter
	it.Init(tree, prefix, prefixLen)
	for {
		raw, ok := it.Next()
		if !ok {
			break
		}
		vm.JoinProbes++
		t := raw
		if useRev {
			t.Cols[0], t.Cols[1] = raw.Cols[1], raw.Cols[0]
		}
		var newlyBound [MaxArity]int32
		numNew := 0
		mismatch := false
		for i := 0; i < atom.Arity; i++ {
			term := atom.Terms[i]
			if !term.IsVar {
				if t.Cols[i] != term.Val {
					mismatch = true
					break
				}
			} else if bound[term.Val] {
				if t.Cols[i] != env[term.Val] {
					mismatch = true
					break
				}
			} else {
				bound[term.Val] = true
				env[term.Val] = t.Cols[i]
				newlyBound[numNew] = term.Val
				numNew++
			}
		}

		if !mismatch {
			vm.evalJoin(r, deltaAtomIdx, atomPos+1, env, bound)
		}

		for k := 0; k < numNew; k++ {
			bound[newlyBound[k]] = false
		}
	}
}

func (vm *DatalogVM) mergeStratum(stratumRels *[MaxRels]int, count int) bool {
	anyNew := false
	for i := 0; i < count; i++ {
		rel := &vm.Rels[stratumRels[i]]
		rel.Delta.Clear()
		if rel.Next.count > 0 {
			anyNew = true
			var it BTreeIter
			var zero [MaxArity]int32
			it.Init(&rel.Next, zero, 0)
			for {
				t, ok := it.Next()
				if !ok {
					break
				}
				if rel.Full.Insert(t) {
					if rel.HasRev {
						rev := t
						rev.Cols[0], rev.Cols[1] = t.Cols[1], t.Cols[0]
						rel.RevIdx.Insert(rev)
					}
					rel.Delta.Insert(t)
				}
			}
			rel.Next.Clear()
		}
	}
	return anyNew
}

func (vm *DatalogVM) Solve() bool {
	if !ComputeStrata(&vm.Tarjan, vm.NumRels, &vm.Rules, vm.NumRules, &vm.Plan) {
		return false
	}

	for st := 0; st < vm.Plan.NumStrata; st++ {
		var stratumRels [MaxRels]int
		sCount := 0
		for rid := 0; rid < vm.NumRels; rid++ {
			if vm.Plan.RelStratum[rid] == st {
				stratumRels[sCount] = rid
				sCount++
			}
		}

		rCount := vm.Plan.StrataCount[st]
		vm.Iterations++
		for k := 0; k < rCount; k++ {
			rIdx := vm.Plan.StrataRules[st][k]
			var env [MaxVars]int32
			var bound [MaxVars]bool
			vm.evalJoin(&vm.Rules[rIdx], -1, 0, &env, &bound)
		}

		for vm.mergeStratum(&stratumRels, sCount) {
			vm.Iterations++
			for k := 0; k < rCount; k++ {
				rIdx := vm.Plan.StrataRules[st][k]
				rule := &vm.Rules[rIdx]
				for dIdx := 0; dIdx < rule.NumPos; dIdx++ {
					depRel := rule.PosBody[dIdx].RelID
					if vm.Plan.RelStratum[depRel] == st && vm.Rels[depRel].Delta.count > 0 {
						var env [MaxVars]int32
						var bound [MaxVars]bool
						vm.evalJoin(rule, dIdx, 0, &env, &bound)
					}
				}
			}
		}
	}

	return true
}
