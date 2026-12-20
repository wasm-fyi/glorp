package main

const (
	MaxVars        = 16
	MaxBodyAtoms   = 6
	MaxNegAtoms    = 4
	MaxConstraints = 4
	MaxRels        = 16
	MaxRules       = 24
)

type Term struct {
	IsVar bool
	Val   int32 // VarID if IsVar, else ConstVal
}

func V(id int32) Term { return Term{IsVar: true, Val: id} }
func C(c int32) Term  { return Term{IsVar: false, Val: c} }

type Atom struct {
	RelID   int
	Negated bool
	Arity   int
	Terms   [MaxArity]Term
}

func Atom1(rel int, t0 Term) Atom {
	return Atom{RelID: rel, Arity: 1, Terms: [MaxArity]Term{t0}}
}

func Atom2(rel int, t0, t1 Term) Atom {
	return Atom{RelID: rel, Arity: 2, Terms: [MaxArity]Term{t0, t1}}
}

func Atom3(rel int, t0, t1, t2 Term) Atom {
	return Atom{RelID: rel, Arity: 3, Terms: [MaxArity]Term{t0, t1, t2}}
}

func NegAtom1(rel int, t0 Term) Atom {
	return Atom{RelID: rel, Negated: true, Arity: 1, Terms: [MaxArity]Term{t0}}
}

func NegAtom2(rel int, t0, t1 Term) Atom {
	return Atom{RelID: rel, Negated: true, Arity: 2, Terms: [MaxArity]Term{t0, t1}}
}

type CmpKind uint8

const (
	CmpNeq CmpKind = iota
	CmpLt
	CmpLe
	CmpEq
)

type Constraint struct {
	Kind CmpKind
	LHS  Term
	RHS  Term
}

type Rule struct {
	Head           Atom
	PosBody        [MaxBodyAtoms]Atom
	NumPos         int
	NegBody        [MaxNegAtoms]Atom
	NumNeg         int
	Constraints    [MaxConstraints]Constraint
	NumConstraints int
}

func (r *Rule) AddPos(a Atom) {
	r.PosBody[r.NumPos] = a
	r.NumPos++
}

func (r *Rule) AddNeg(a Atom) {
	r.NegBody[r.NumNeg] = a
	r.NumNeg++
}

func (r *Rule) AddCmp(k CmpKind, l, rhs Term) {
	r.Constraints[r.NumConstraints] = Constraint{Kind: k, LHS: l, RHS: rhs}
	r.NumConstraints++
}

type StrataPlan struct {
	RelStratum  [MaxRels]int
	StrataRules [MaxRels][MaxRules]int
	StrataCount [MaxRels]int
	NumStrata   int
}

type tarjanState struct {
	adj      [MaxRels][MaxRels]uint8 // bit 0 = pos edge, bit 1 = neg edge
	indices  [MaxRels]int
	lowlink  [MaxRels]int
	onStack  [MaxRels]bool
	stack    [MaxRels]int
	stackTop int
	index    int
	compOf   [MaxRels]int
	comps    [MaxRels][MaxRels]int
	compSize [MaxRels]int
	numComps int
}

func (ts *tarjanState) strongConnect(v int, numRels int) {
	ts.indices[v] = ts.index
	ts.lowlink[v] = ts.index
	ts.index++
	ts.stack[ts.stackTop] = v
	ts.stackTop++
	ts.onStack[v] = true

	for w := 0; w < numRels; w++ {
		if ts.adj[v][w] == 0 {
			continue
		}
		if ts.indices[w] == -1 {
			ts.strongConnect(w, numRels)
			if ts.lowlink[w] < ts.lowlink[v] {
				ts.lowlink[v] = ts.lowlink[w]
			}
		} else if ts.onStack[w] {
			if ts.indices[w] < ts.lowlink[v] {
				ts.lowlink[v] = ts.indices[w]
			}
		}
	}

	if ts.lowlink[v] == ts.indices[v] {
		cid := ts.numComps
		ts.numComps++
		ts.compSize[cid] = 0
		for {
			ts.stackTop--
			w := ts.stack[ts.stackTop]
			ts.onStack[w] = false
			ts.compOf[w] = cid
			ts.comps[cid][ts.compSize[cid]] = w
			ts.compSize[cid]++
			if w == v {
				break
			}
		}
	}
}

// ComputeStrata runs zero-allocation Tarjan SCC + topological stratification.
func ComputeStrata(ts *tarjanState, numRels int, rules *[MaxRules]Rule, numRules int, plan *StrataPlan) bool {
	ts.index = 0
	ts.stackTop = 0
	ts.numComps = 0
	for i := 0; i < numRels; i++ {
		ts.indices[i] = -1
		ts.lowlink[i] = 0
		ts.onStack[i] = false
		for j := 0; j < numRels; j++ {
			ts.adj[i][j] = 0
		}
	}
	for rIdx := 0; rIdx < numRules; rIdx++ {
		r := &rules[rIdx]
		h := r.Head.RelID
		for i := 0; i < r.NumPos; i++ {
			ts.adj[h][r.PosBody[i].RelID] |= 1
		}
		for i := 0; i < r.NumNeg; i++ {
			ts.adj[h][r.NegBody[i].RelID] |= 2
		}
	}

	for i := 0; i < numRels; i++ {
		if ts.indices[i] == -1 {
			ts.strongConnect(i, numRels)
		}
	}

	// Reject unstratifiable negative recursion inside any SCC
	for u := 0; u < numRels; u++ {
		for w := 0; w < numRels; w++ {
			if (ts.adj[u][w]&2) != 0 && ts.compOf[u] == ts.compOf[w] {
				return false
			}
		}
	}

	var compStratum [MaxRels]int
	maxStratum := 0
	for cid := 0; cid < ts.numComps; cid++ {
		st := 0
		for k := 0; k < ts.compSize[cid]; k++ {
			u := ts.comps[cid][k]
			for w := 0; w < numRels; w++ {
				mask := ts.adj[u][w]
				if mask == 0 {
					continue
				}
				depCid := ts.compOf[w]
				if depCid != cid {
					cand := compStratum[depCid]
					if (mask & 2) != 0 {
						cand++
					}
					if cand > st {
						st = cand
					}
				}
			}
		}
		compStratum[cid] = st
		if st > maxStratum {
			maxStratum = st
		}
	}

	for r := 0; r < numRels; r++ {
		plan.RelStratum[r] = compStratum[ts.compOf[r]]
	}
	plan.NumStrata = maxStratum + 1
	for st := 0; st < plan.NumStrata; st++ {
		plan.StrataCount[st] = 0
	}
	for rIdx := 0; rIdx < numRules; rIdx++ {
		st := plan.RelStratum[rules[rIdx].Head.RelID]
		idx := plan.StrataCount[st]
		plan.StrataRules[st][idx] = rIdx
		plan.StrataCount[st] = idx + 1
	}
	for st := 0; st < plan.NumStrata; st++ {
		n := plan.StrataCount[st]
		for i := 1; i < n; i++ {
			key := plan.StrataRules[st][i]
			j := i - 1
			for j >= 0 && plan.StrataRules[st][j] > key {
				plan.StrataRules[st][j+1] = plan.StrataRules[st][j]
				j--
			}
			plan.StrataRules[st][j+1] = key
		}
	}
	return true
}
