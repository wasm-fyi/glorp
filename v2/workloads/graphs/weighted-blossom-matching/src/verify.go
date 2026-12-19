package main

import (
	"encoding/binary"
	"hash/fnv"
	"sort"
)

// verifyAndDigest strictly verifies primal perfection, dual non-negativity,
// dual feasibility on every edge (accounting for nested blossoms), and exact
// LP strong duality:
//   2 * sum_{e in M} origW(e) == sum_v (bigW - dualVar[v]) - sum_{active B} ((|B|-1)/2) * dualVar[B]
// Wait: let's check the sign!
//   2 * W'(e) = 2*bigW - 2*origW(e) <= dualVar[u] + dualVar[v] + sum_{B: u,v in B} dualVar[B]
//   => 2*origW(e) >= 2*bigW - dualVar[u] - dualVar[v] - sum_{B: u,v in B} dualVar[B]
//   Summing over all N/2 matched edges (covering every v once, and (|B|-1)/2 edges per active B):
//   2 * sum_{e in M} origW(e) == N*bigW - sum_v dualVar[v] - sum_{active B} ((|B|-1)/2) * dualVar[B].
func (s *Solver) verifyAndDigest(g *Graph) SolveResult {
	n := s.n
	m := s.m

	// 1. Verify perfect matching symmetry and accumulate primal min weight
	var primalCost int64
	s.edgeOrder = s.edgeOrder[:0]
	for v := 0; v < n; v++ {
		p := s.mate[v]
		if p == NoVertex {
			return SolveResult{OK: false, ErrorCode: 0x2001}
		}
		u := s.endpoint[p]
		if u < 0 || u >= n || s.endpoint[p^1] != v {
			return SolveResult{OK: false, ErrorCode: 0x2002}
		}
		if s.mate[u] != (p ^ 1) {
			return SolveResult{OK: false, ErrorCode: 0x2003}
		}
		if v < u {
			k := p >> 1
			primalCost += s.origW[k]
			s.edgeOrder = append(s.edgeOrder, k)
		}
	}
	if len(s.edgeOrder) != n/2 {
		return SolveResult{OK: false, ErrorCode: 0x2004}
	}

	// 2. Collect all active non-trivial blossoms and verify dualVar[B] >= 0
	//    Compute membership bit/depth table and blossom vertex counts.
	var blossomDualTerm int64
	s.verifyBloss = s.verifyBloss[:0]
	for b := n; b < 2*n; b++ {
		if s.blossomBase[b] == NoVertex {
			continue
		}
		if s.dualVar[b] < 0 {
			return SolveResult{OK: false, ErrorCode: 0x2005}
		}
		s.blossomVerts = s.collectBlossomLeaves(b, s.blossomVerts[:0])
		sz := len(s.blossomVerts)
		if (sz & 1) == 0 || sz < 3 {
			return SolveResult{OK: false, ErrorCode: 0x2006}
		}
		blossomDualTerm += int64((sz-1)/2) * s.dualVar[b]
		if s.dualVar[b] > 0 {
			s.verifyBloss = append(s.verifyBloss, b)
		}
	}

	// 3. Verify LP Strong Duality exact identity
	var sumVertexDual int64
	for v := 0; v < n; v++ {
		sumVertexDual += s.dualVar[v]
	}
	dualObj2x := int64(n)*s.bigW - sumVertexDual - blossomDualTerm
	if 2*primalCost != dualObj2x {
		return SolveResult{
			OK:              false,
			ErrorCode:       0x2007,
			MinWeight:       primalCost,
			DualObjective2x: dualObj2x,
		}
	}

	// 4. Verify dual feasibility on EVERY edge in E (including nested blossom duals)
	for k := 0; k < m; k++ {
		u := s.endpoint[2*k]
		v := s.endpoint[2*k+1]
		lhs := s.dualVar[u] + s.dualVar[v]

		// Walk ancestors of u and v in the blossom forest to sum dualVar[B] for all B containing both u and v
		if s.inBlossom[u] == s.inBlossom[v] {
			// Find all common blossom ancestors of u and v
			a := s.blossomParent[u]
			for a != NoVertex {
				// Check if a is also an ancestor of v
				c := s.blossomParent[v]
				for c != NoVertex {
					if c == a {
						lhs += s.dualVar[a]
						break
					}
					c = s.blossomParent[c]
				}
				a = s.blossomParent[a]
			}
		}

		rhs := 2 * s.weight[k]
		if lhs < rhs {
			return SolveResult{OK: false, ErrorCode: 0x2008}
		}
		// Complementary slackness: matched edges must be exact tight
		if s.mate[u] == 2*k+1 && lhs != rhs {
			return SolveResult{OK: false, ErrorCode: 0x2009}
		}
	}

	// 5. Canonicalize matched edges using stdlib sort and hash via stdlib hash/fnv + encoding/binary
	sort.Ints(s.edgeOrder)

	h := fnv.New64a()
	var buf [8]byte
	binary.LittleEndian.PutUint64(buf[:], uint64(primalCost))
	h.Write(buf[:])
	binary.LittleEndian.PutUint64(buf[:], uint64(dualObj2x))
	h.Write(buf[:])
	binary.LittleEndian.PutUint64(buf[:], uint64(len(s.verifyBloss)))
	h.Write(buf[:])

	for _, k := range s.edgeOrder {
		u := uint32(s.endpoint[2*k])
		v := uint32(s.endpoint[2*k+1])
		if u > v {
			u, v = v, u
		}
		binary.LittleEndian.PutUint32(buf[0:4], u)
		binary.LittleEndian.PutUint32(buf[4:8], v)
		h.Write(buf[:])
	}

	return SolveResult{
		OK:               true,
		MinWeight:        primalCost,
		DualObjective2x:  dualObj2x,
		BlossomsFormed:   s.blossomsFormed,
		BlossomsExpanded: s.blossomsExpanded,
		DualUpdates:      s.dualUpdates,
		HeapPops:         s.heapPops,
		Digest:           h.Sum64(),
	}
}
