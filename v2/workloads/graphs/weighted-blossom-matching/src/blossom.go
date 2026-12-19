package main

func (s *Solver) loadGraph(g *Graph) {
	n := g.N
	m := len(g.Edges)
	s.n = n
	s.m = m
	s.blossomsFormed = 0
	s.blossomsExpanded = 0
	s.dualUpdates = 0
	s.heapPops = 0

	// Find max original weight to transform min-weight perfect matching
	// into positive max-weight perfect matching: W'(e) = bigW - origW(e) > 0
	maxOrig := g.Edges[0].W
	for i := 1; i < m; i++ {
		if g.Edges[i].W > maxOrig {
			maxOrig = g.Edges[i].W
		}
	}
	s.bigW = maxOrig + 1

	s.origW = s.origW[:0]
	s.weight = s.weight[:0]
	s.endpoint = s.endpoint[:0]
	s.adjNext = s.adjNext[:0]
	s.adjEndp = s.adjEndp[:0]

	for i := 0; i < n; i++ {
		s.adjHead[i] = NoEdge
	}

	maxW := int64(0)
	for k := 0; k < m; k++ {
		e := g.Edges[k]
		u := int(e.U)
		v := int(e.V)
		wt := s.bigW - e.W
		if wt > maxW {
			maxW = wt
		}
		s.origW = append(s.origW, e.W)
		s.weight = append(s.weight, wt)
		s.endpoint = append(s.endpoint, u, v)

		// Adjacency from u -> endpoint 2*k+1 (points to v)
		idx1 := len(s.adjNext)
		s.adjEndp = append(s.adjEndp, 2*k+1)
		s.adjNext = append(s.adjNext, s.adjHead[u])
		s.adjHead[u] = idx1

		// Adjacency from v -> endpoint 2*k (points to u)
		idx2 := len(s.adjNext)
		s.adjEndp = append(s.adjEndp, 2*k)
		s.adjNext = append(s.adjNext, s.adjHead[v])
		s.adjHead[v] = idx2
	}
	s.maxW = maxW

	// Initialize trivial blossoms 0..n-1 and unused blossom pool n..2n-1
	for i := 0; i < n; i++ {
		s.mate[i] = NoVertex
		s.inBlossom[i] = i
		s.blossomParent[i] = NoVertex
		s.blossomBase[i] = i
		s.blossomChilds[i] = s.blossomChilds[i][:0]
		s.blossomEndps[i] = s.blossomEndps[i][:0]
		s.dualVar[i] = maxW
		s.label[i] = 0
		s.labelEnd[i] = NoVertex
		s.bestEdge[i] = NoEdge
	}
	s.unusedBlossoms = s.unusedBlossoms[:0]
	for i := n; i < 2*n; i++ {
		s.blossomParent[i] = NoVertex
		s.blossomBase[i] = NoVertex
		s.blossomChilds[i] = s.blossomChilds[i][:0]
		s.blossomEndps[i] = s.blossomEndps[i][:0]
		s.dualVar[i] = 0
		s.label[i] = 0
		s.labelEnd[i] = NoVertex
		s.bestEdge[i] = NoEdge
		s.unusedBlossoms = append(s.unusedBlossoms, i)
	}
}

func (s *Solver) slack(k int) int64 {
	u := s.endpoint[2*k]
	v := s.endpoint[2*k+1]
	return s.dualVar[u] + s.dualVar[v] - 2*s.weight[k]
}

// Collect all leaf vertices belonging to blossom b into dst (appended)
func (s *Solver) collectBlossomLeaves(b int, dst []int) []int {
	if b < s.n {
		return append(dst, b)
	}
	for _, c := range s.blossomChilds[b] {
		dst = s.collectBlossomLeaves(c, dst)
	}
	return dst
}

// Assign label t (1 = S, 2 = T) to top-level blossom containing vertex w,
// reached via endpoint p (endpoint[p] == w, endpoint[p^1] == predecessor).
func (s *Solver) assignLabel(w, t, p int) {
	b := s.inBlossom[w]
	s.label[w] = t
	s.label[b] = t
	s.labelEnd[w] = p
	s.labelEnd[b] = p
	s.bestEdge[w] = NoEdge
	s.bestEdge[b] = NoEdge

	if t == 1 {
		// S-blossom: enqueue all constituent vertices for edge scanning
		s.queue = s.collectBlossomLeaves(b, s.queue)
	} else if t == 2 {
		// T-blossom: if non-trivial, schedule dual-zero expansion event
		if b >= s.n {
			s.pqExp.PushEvent(2*s.curDel+s.dualVar[b], int32(b), 0)
		}
		// Immediately label matched partner of base(b) as S
		base := s.blossomBase[b]
		mp := s.mate[base]
		if mp != NoVertex {
			s.assignLabel(s.endpoint[mp], 1, mp)
		}
	}
}

// Trace alternating paths from S-vertices v and w up to their LCA (blossom base)
// or return NoVertex if they belong to two different alternating trees (augmenting path).
func (s *Solver) scanBlossom(v, w int) int {
	s.pathScratch = s.pathScratch[:0]
	base := NoVertex

	for v != NoVertex || w != NoVertex {
		b := s.inBlossom[v]
		if (s.label[b] & 4) != 0 {
			base = s.blossomBase[b]
			break
		}
		s.pathScratch = append(s.pathScratch, b)
		s.label[b] = 5 // mark S-blossom visited

		if s.labelEnd[b] == NoVertex {
			v = NoVertex
		} else {
			v = s.endpoint[s.labelEnd[b]^1]
			bT := s.inBlossom[v]
			v = s.endpoint[s.labelEnd[bT]^1]
		}
		if w != NoVertex {
			v, w = w, v
		}
	}

	for _, b := range s.pathScratch {
		s.label[b] = 1
	}
	return base
}

// Contract an odd cycle containing edge k = (v, w) with LCA base vertex `base`
// into a new top-level S-blossom.
func (s *Solver) addBlossom(base, k int) {
	v := s.endpoint[2*k]
	w := s.endpoint[2*k+1]
	bb := s.inBlossom[base]
	bv := s.inBlossom[v]
	bw := s.inBlossom[w]

	// Allocate new blossom id from unused pool
	last := len(s.unusedBlossoms) - 1
	b := s.unusedBlossoms[last]
	s.unusedBlossoms = s.unusedBlossoms[:last]
	s.blossomsFormed++

	s.blossomBase[b] = base
	s.blossomParent[b] = NoVertex
	s.blossomParent[bb] = b

	path := s.blossomChilds[b][:0]
	endps := s.blossomEndps[b][:0]

	// Trace back from v to base
	for bv != bb {
		s.blossomParent[bv] = b
		path = append(path, bv)
		endps = append(endps, s.labelEnd[bv])
		v = s.endpoint[s.labelEnd[bv]^1]
		bv = s.inBlossom[v]
	}
	path = append(path, bb)

	// Reverse path and endps so order runs bb -> ... -> bv
	for i, j := 0, len(path)-1; i < j; i, j = i+1, j-1 {
		path[i], path[j] = path[j], path[i]
	}
	for i, j := 0, len(endps)-1; i < j; i, j = i+1, j-1 {
		endps[i], endps[j] = endps[j], endps[i]
	}

	// Closing edge k from bv to bw: endpoint[2*k+1] == w (in bw), endpoint[2*k] == v (in bv)
	endps = append(endps, 2*k+1)

	// Trace back from w to base
	for bw != bb {
		s.blossomParent[bw] = b
		path = append(path, bw)
		endps = append(endps, s.labelEnd[bw]^1)
		w = s.endpoint[s.labelEnd[bw]^1]
		bw = s.inBlossom[w]
	}

	s.blossomChilds[b] = path
	s.blossomEndps[b] = endps
	s.label[b] = 1
	s.labelEnd[b] = s.labelEnd[bb]
	s.dualVar[b] = 0

	// Relabel all vertices inside newly formed blossom and enqueue former T-vertices
	s.blossomVerts = s.collectBlossomLeaves(b, s.blossomVerts[:0])
	for _, leaf := range s.blossomVerts {
		if s.label[s.inBlossom[leaf]] == 2 {
			// Former T-vertex becomes an S-vertex and must scan its incident edges
			s.queue = append(s.queue, leaf)
		}
		s.inBlossom[leaf] = b
	}
}

// Expand non-trivial blossom b (either end-of-stage cleanup or T-blossom dual==0)
func (s *Solver) expandBlossom(b int, endStage bool) {
	s.blossomsExpanded++
	childs := s.blossomChilds[b]
	endps := s.blossomEndps[b]
	m := len(childs)

	// Detach children and recursively expand zero-dual sub-blossoms at end of stage
	for i := 0; i < m; i++ {
		c := childs[i]
		s.blossomParent[c] = NoVertex
		if c < s.n {
			s.inBlossom[c] = c
		} else if endStage && s.dualVar[c] == 0 {
			s.expandBlossom(c, endStage)
		} else {
			s.blossomVerts = s.collectBlossomLeaves(c, s.blossomVerts[:0])
			for _, leaf := range s.blossomVerts {
				s.inBlossom[leaf] = c
			}
		}
	}

	if !endStage && s.label[b] == 2 {
		// T-blossom expanded during stage: restore alternating labels from entry child to base child
		entryEndp := s.labelEnd[b]
		entryChild := s.inBlossom[s.endpoint[entryEndp]]
		j := 0
		for j < m && childs[j] != entryChild {
			j++
		}

		// Choose even-length direction around odd cycle from j to 0
		var jstep, endpTrick int
		if (j & 1) != 0 {
			jstep = 1
			endpTrick = 0
		} else {
			jstep = -1
			endpTrick = 1
		}

		p := entryEndp
		for j != 0 {
			// Label current child T (assignLabel automatically labels its matched neighbor S)
			s.label[s.endpoint[p]] = 0
			s.label[s.inBlossom[s.endpoint[p]]] = 0
			s.assignLabel(s.endpoint[p], 2, p)

			// Step past the matched child across unmatched edge to next T-child
			// Edge between j and j+jstep is matched; edge between j+jstep and j+2*jstep is unmatched
			var eIdx int
			if jstep == 1 {
				eIdx = (j + 1) % m
			} else {
				eIdx = j - 2
			}
			p = endps[eIdx] ^ endpTrick
			s.allowEdge[p>>1] = true
			j = (j + 2*jstep + m) % m
		}

		// Base sub-blossom childs[0] receives label T directly (its external mate is already S)
		bv := childs[0]
		s.label[s.endpoint[p]] = 2
		s.label[bv] = 2
		s.labelEnd[s.endpoint[p]] = p
		s.labelEnd[bv] = p
		s.bestEdge[bv] = NoEdge
		if bv >= s.n {
			s.pqExp.PushEvent(2*s.curDel+s.dualVar[bv], int32(bv), 0)
		}

		// Remaining sub-blossoms on the odd-length side become free (label == 0).
		// Re-register edges from already-scanned S-vertices into pqFree.
		for i := 0; i < m; i++ {
			c := childs[i]
			if s.label[c] == 0 {
				s.blossomVerts = s.collectBlossomLeaves(c, s.blossomVerts[:0])
				for _, y := range s.blossomVerts {
					for ePtr := s.adjHead[y]; ePtr != NoEdge; ePtr = s.adjNext[ePtr] {
						ep := s.adjEndp[ePtr]
						x := s.endpoint[ep]
						bx := s.inBlossom[x]
						if bx != c && s.label[bx] == 1 {
							k := ep >> 1
							sl := s.slack(k)
							s.pqFree.PushEvent(s.curDel+sl, int32(k), int32(y))
						}
					}
				}
			}
		}
	}

	// Recycle blossom slot b
	s.label[b] = 0
	s.labelEnd[b] = NoVertex
	s.blossomChilds[b] = s.blossomChilds[b][:0]
	s.blossomEndps[b] = s.blossomEndps[b][:0]
	s.blossomBase[b] = NoVertex
	s.bestEdge[b] = NoEdge
	s.unusedBlossoms = append(s.unusedBlossoms, b)
}

// Recursively rotate matching inside non-trivial blossom b so vertex v becomes its new base.
func (s *Solver) augmentBlossom(b, v int) {
	// Find child sub-blossom t containing v
	t := v
	for s.blossomParent[t] != b {
		t = s.blossomParent[t]
	}
	if t >= s.n {
		s.augmentBlossom(t, v)
	}

	childs := s.blossomChilds[b]
	endps := s.blossomEndps[b]
	m := len(childs)
	i := 0
	for i < m && childs[i] != t {
		i++
	}

	// Walk even-length path from i to 0, flipping matched pairs along the cycle
	if (i & 1) != 0 {
		// Forward: pairs (i+1, i+2), (i+3, i+4), ..., (m-1, 0)
		for j := i + 1; j < m; j += 2 {
			p := endps[j]
			u1 := s.endpoint[p^1]
			u2 := s.endpoint[p]
			c1 := childs[j]
			c2 := childs[(j+1)%m]
			if c1 >= s.n {
				s.augmentBlossom(c1, u1)
			}
			if c2 >= s.n {
				s.augmentBlossom(c2, u2)
			}
			s.mate[u1] = p
			s.mate[u2] = p ^ 1
		}
	} else {
		// Backward: pairs (i-1, i-2), ..., (1, 0)
		for j := i - 1; j >= 1; j -= 2 {
			p := endps[j-1]
			u1 := s.endpoint[p^1] // in childs[j-1]
			u2 := s.endpoint[p]   // in childs[j]
			c1 := childs[j-1]
			c2 := childs[j]
			if c2 >= s.n {
				s.augmentBlossom(c2, u2)
			}
			if c1 >= s.n {
				s.augmentBlossom(c1, u1)
			}
			s.mate[u1] = p
			s.mate[u2] = p ^ 1
		}
	}

	// Rotate childs and endps left by i so t becomes index 0
	if i != 0 {
		s.pathScratch = append(s.pathScratch[:0], childs...)
		s.endpScratch = append(s.endpScratch[:0], endps...)
		for k := 0; k < m; k++ {
			childs[k] = s.pathScratch[(i+k)%m]
			endps[k] = s.endpScratch[(i+k)%m]
		}
	}
	s.blossomBase[b] = s.blossomBase[childs[0]]
}

// Augment the matching along the augmenting path discovered via tight S-S edge k.
func (s *Solver) augmentMatching(k int) {
	v := s.endpoint[2*k]
	w := s.endpoint[2*k+1]

	// Augment both halves: (v, 2*k+1) and (w, 2*k)
	for dir := 0; dir < 2; dir++ {
		var cur, p int
		if dir == 0 {
			cur = v
			p = 2*k + 1
		} else {
			cur = w
			p = 2 * k
		}

		for {
			bs := s.inBlossom[cur]
			if bs >= s.n {
				s.augmentBlossom(bs, cur)
			}
			s.mate[cur] = p

			if s.labelEnd[bs] == NoVertex {
				break
			}
			// Step to parent T-blossom
			t := s.endpoint[s.labelEnd[bs]^1]
			bt := s.inBlossom[t]
			// Step to grandparent S-blossom
			pe := s.labelEnd[bt]
			cur = s.endpoint[pe^1]
			j := s.endpoint[pe]
			if bt >= s.n {
				s.augmentBlossom(bt, j)
			}
			s.mate[j] = pe ^ 1
			p = pe
		}
	}
}

// Clean stale top entries from pqFree and return (ok, delta, edgeIdx)
func (s *Solver) peekFreeDelta() (bool, int64, int) {
	for s.pqFree.Len() > 0 {
		top := s.pqFree.items[0]
		k := int(top.Id)
		u := s.endpoint[2*k]
		v := s.endpoint[2*k+1]
		bu := s.inBlossom[u]
		bv := s.inBlossom[v]
		valid := false
		if bu != bv && ((s.label[bu] == 1 && s.label[bv] == 0) || (s.label[bu] == 0 && s.label[bv] == 1)) {
			sl := s.slack(k)
			if top.Key == s.curDel+sl {
				valid = true
				return true, sl, k
			}
		}
		if !valid {
			s.pqFree.PopEvent()
			s.heapPops++
		}
	}
	return false, 0, NoEdge
}

// Clean stale top entries from pqSS and return (ok, delta, edgeIdx)
func (s *Solver) peekSSDelta() (bool, int64, int) {
	for s.pqSS.Len() > 0 {
		top := s.pqSS.items[0]
		k := int(top.Id)
		u := s.endpoint[2*k]
		v := s.endpoint[2*k+1]
		bu := s.inBlossom[u]
		bv := s.inBlossom[v]
		if bu != bv && s.label[bu] == 1 && s.label[bv] == 1 {
			sl := s.slack(k)
			if top.Key == 2*s.curDel+sl {
				return true, sl / 2, k
			}
		}
		s.pqSS.PopEvent()
		s.heapPops++
	}
	return false, 0, NoEdge
}

// Clean stale top entries from pqExp and return (ok, delta, blossomId)
func (s *Solver) peekExpDelta() (bool, int64, int) {
	for s.pqExp.Len() > 0 {
		top := s.pqExp.items[0]
		b := int(top.Id)
		if b >= s.n && s.blossomParent[b] == NoVertex && s.label[b] == 2 {
			dv := s.dualVar[b]
			if top.Key == 2*s.curDel+dv {
				return true, dv / 2, b
			}
		}
		s.pqExp.PopEvent()
		s.heapPops++
	}
	return false, 0, NoVertex
}

// Solve minimum-weight perfect matching via Edmonds' primal-dual blossom algorithm.
func (s *Solver) solve(g *Graph) SolveResult {
	s.loadGraph(g)
	n := s.n
	m := s.m

	// At most n/2 stages to find a perfect matching
	for stage := 0; stage < n/2; stage++ {
		// Reset alternating forest and stage event queues
		for i := 0; i < 2*n; i++ {
			s.label[i] = 0
			s.labelEnd[i] = NoVertex
			s.bestEdge[i] = NoEdge
		}
		for i := 0; i < m; i++ {
			s.allowEdge[i] = false
		}
		s.queue = s.queue[:0]
		s.queueHead = 0
		s.curDel = 0
		s.pqFree.Reset()
		s.pqSS.Reset()
		s.pqExp.Reset()

		// All unmatched vertices are roots of S-trees
		unmatched := 0
		for v := 0; v < n; v++ {
			if s.mate[v] == NoVertex && s.label[s.inBlossom[v]] == 0 {
				s.assignLabel(v, 1, NoVertex)
				unmatched++
			}
		}
		if unmatched == 0 {
			break
		}

		augmented := false
		for !augmented {
			// Phase A: BFS scan over queued S-vertices
			for s.queueHead < len(s.queue) && !augmented {
				v := s.queue[s.queueHead]
				s.queueHead++
				bv := s.inBlossom[v]

				for ePtr := s.adjHead[v]; ePtr != NoEdge; ePtr = s.adjNext[ePtr] {
					p := s.adjEndp[ePtr]
					k := p >> 1
					w := s.endpoint[p]
					bw := s.inBlossom[w]
					if bv == bw {
						continue
					}

					var kSlack int64
					if !s.allowEdge[k] {
						kSlack = s.slack(k)
						if kSlack <= 0 {
							s.allowEdge[k] = true
						}
					}

					if s.allowEdge[k] {
						if s.label[bw] == 0 {
							// Extend alternating tree: w becomes T, its mate becomes S
							s.assignLabel(w, 2, p)
						} else if s.label[bw] == 1 {
							// Two S-blossoms met via tight edge: blossom or augmenting path!
							base := s.scanBlossom(v, w)
							if base != NoVertex {
								s.addBlossom(base, k)
								bv = s.inBlossom[v]
							} else {
								s.augmentMatching(k)
								augmented = true
								break
							}
						} else if s.label[w] == 0 {
							s.label[w] = 2
							s.labelEnd[w] = p
						}
					} else if s.label[bw] == 1 {
						// S-S non-tight edge: schedule in pqSS
						s.pqSS.PushEvent(2*s.curDel+kSlack, int32(k), 0)
					} else if s.label[bw] == 0 {
						// S-free non-tight edge: schedule in pqFree
						s.pqFree.PushEvent(s.curDel+kSlack, int32(k), int32(w))
					}
				}
			}

			if augmented {
				break
			}

			// Phase B: Dual update using the three slack priority queues
			ok2, d2, e2 := s.peekFreeDelta()
			ok3, d3, e3 := s.peekSSDelta()
			ok4, d4, b4 := s.peekExpDelta()

			deltaType := -1
			var delta int64
			deltaArg := -1

			if ok2 {
				deltaType = 2
				delta = d2
				deltaArg = e2
			}
			if ok3 && (deltaType == -1 || d3 < delta) {
				deltaType = 3
				delta = d3
				deltaArg = e3
			}
			if ok4 && (deltaType == -1 || d4 < delta) {
				deltaType = 4
				delta = d4
				deltaArg = b4
			}

			if deltaType == -1 {
				// No augmenting path possible -> graph has no perfect matching
				return SolveResult{OK: false, ErrorCode: 0x1001}
			}

			// Apply dual step to all labeled vertices and top-level non-trivial blossoms
			if delta > 0 {
				s.curDel += delta
				s.dualUpdates++
				for v := 0; v < n; v++ {
					lv := s.label[s.inBlossom[v]]
					if lv == 1 {
						s.dualVar[v] -= delta
					} else if lv == 2 {
						s.dualVar[v] += delta
					}
				}
				for b := n; b < 2*n; b++ {
					if s.blossomBase[b] != NoVertex && s.blossomParent[b] == NoVertex {
						if s.label[b] == 1 {
							s.dualVar[b] += 2 * delta
						} else if s.label[b] == 2 {
							s.dualVar[b] -= 2 * delta
						}
					}
				}
			}

			// Pop and execute the winning event
			switch deltaType {
			case 2:
				s.pqFree.PopEvent()
				s.heapPops++
				s.allowEdge[deltaArg] = true
				u := s.endpoint[2*deltaArg]
				v := s.endpoint[2*deltaArg+1]
				if s.label[s.inBlossom[u]] == 1 {
					s.queue = append(s.queue, u)
				} else {
					s.queue = append(s.queue, v)
				}
			case 3:
				s.pqSS.PopEvent()
				s.heapPops++
				s.allowEdge[deltaArg] = true
				s.queue = append(s.queue, s.endpoint[2*deltaArg])
			case 4:
				s.pqExp.PopEvent()
				s.heapPops++
				s.expandBlossom(deltaArg, false)
			}
		}

		// End-of-stage cleanup: expand any top-level S-blossoms with dualVar == 0
		for b := n; b < 2*n; b++ {
			if s.blossomParent[b] == NoVertex && s.blossomBase[b] != NoVertex &&
				s.label[b] == 1 && s.dualVar[b] == 0 {
				s.expandBlossom(b, true)
			}
		}
	}

	return s.verifyAndDigest(g)
}
