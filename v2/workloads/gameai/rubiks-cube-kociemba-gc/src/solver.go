package main

const (
	MaxSolutionLen = 32
)

// KociembaSolver holds search state for two-phase IDA* solving (zero heap allocs).
type KociembaSolver struct {
	startCube CubieCube
	p1Moves   [MaxSolutionLen]uint8
	p2Moves   [MaxSolutionLen]uint8
	bestMoves [MaxSolutionLen]uint8
	bestLen   int
	targetLen int
	maxNodes  uint64
	nodesP1   uint64
	nodesP2   uint64
	found     bool
	stop      bool
}

// skipFace returns true if applying face `f` immediately after `lastFace` is redundant.
// Opposite faces: U(0)/D(3), R(1)/L(4), F(2)/B(5). Canonical order enforces U before D, R before L, F before B.
func skipFace(f, lastFace int) bool {
	if lastFace < 0 {
		return false
	}
	if f == lastFace {
		return true
	}
	// Canonicalize commuting opposite faces: forbid D(3) after U(0)? No, forbid U(0) after D(3), R(1) after L(4), F(2) after B(5).
	if lastFace-f == 3 {
		return true
	}
	return false
}

// Solve finds a short solution (<= targetLen moves, or best found within node budget).
func (s *KociembaSolver) Solve(cube CubieCube, targetLen int, maxNodes uint64) ([]uint8, uint64, uint64) {
	s.startCube = cube
	s.bestLen = MaxSolutionLen + 1
	s.targetLen = targetLen
	s.maxNodes = maxNodes
	s.nodesP1 = 0
	s.nodesP2 = 0
	s.found = false
	s.stop = false

	if cube.IsSolved() {
		s.bestLen = 0
		s.found = true
		return s.bestMoves[:0], 0, 0
	}

	twist := GetTwist(cube)
	flip := GetFlip(cube)
	slice := GetUDSlice(cube)
	minP1 := int(phase1Heuristic(twist, flip, slice))

	for depth1 := minP1; depth1 <= 12; depth1++ {
		if s.found && depth1 >= s.bestLen {
			break
		}
		if s.stop {
			break
		}
		s.searchPhase1(twist, flip, slice, 0, depth1, -1)
		if s.found && s.bestLen <= s.targetLen {
			break
		}
	}

	if !s.found {
		return nil, s.nodesP1, s.nodesP2
	}
	return s.bestMoves[:s.bestLen], s.nodesP1, s.nodesP2
}

func (s *KociembaSolver) searchPhase1(twist, flip, slice uint16, depth, maxDepth, lastFace int) {
	if s.stop {
		return
	}
	rem := maxDepth - depth
	h := int(phase1Heuristic(twist, flip, slice))
	if h > rem {
		return
	}
	if rem == 0 {
		// Reached G1 subgroup! Enforce that the final Phase-1 move is NOT already in G1
		// (unless maxDepth == 0), avoiding duplicate G1 solutions at shorter depth1.
		if depth > 0 {
			lastM := s.p1Moves[depth-1]
			if HTMToG1Move[lastM] != 255 {
				return
			}
		}
		s.runPhase2(depth, lastFace)
		return
	}

	s.nodesP1++
	if s.found && (s.nodesP1+s.nodesP2) >= s.maxNodes {
		s.stop = true
		return
	}

	for f := 0; f < 6; f++ {
		if skipFace(f, lastFace) {
			continue
		}
		base := f * 3
		for p := 0; p < 3; p++ {
			m := uint8(base + p)
			s.p1Moves[depth] = m
			s.searchPhase1(
				TwistMove[twist][m],
				FlipMove[flip][m],
				SliceMove[slice][m],
				depth+1,
				maxDepth,
				f,
			)
			if s.stop || (s.found && depth+1 >= s.bestLen) {
				return
			}
		}
	}
}

func (s *KociembaSolver) runPhase2(depth1 int, lastFaceP1 int) {
	// Reconstruct cubie state at G1 entry to read exact Phase 2 coordinates.
	cur := s.startCube
	for i := 0; i < depth1; i++ {
		cur = Multiply(cur, MoveCubes[s.p1Moves[i]])
	}
	cp := GetCP(cur)
	udep := GetUDEP(cur)
	sp := GetSlicePerm(cur)

	h2 := int(phase2Heuristic(cp, udep, sp))
	maxD2 := s.bestLen - 1 - depth1
	if maxD2 > 18 {
		maxD2 = 18
	}
	if h2 > maxD2 {
		return
	}

	for depth2 := h2; depth2 <= maxD2; depth2++ {
		if s.searchPhase2(cp, udep, sp, 0, depth2, lastFaceP1) {
			total := depth1 + depth2
			if total < s.bestLen {
				s.bestLen = total
				for i := 0; i < depth1; i++ {
					s.bestMoves[i] = s.p1Moves[i]
				}
				for i := 0; i < depth2; i++ {
					s.bestMoves[depth1+i] = s.p2Moves[i]
				}
				s.found = true
				if s.bestLen <= s.targetLen {
					s.stop = true
				}
			}
			return
		}
		if s.stop {
			return
		}
	}
}

func (s *KociembaSolver) searchPhase2(cp, udep uint16, sp uint8, depth, maxDepth, lastFace int) bool {
	rem := maxDepth - depth
	h := int(phase2Heuristic(cp, udep, sp))
	if h > rem {
		return false
	}
	if rem == 0 {
		return cp == 0 && udep == 0 && sp == 0
	}

	s.nodesP2++
	if s.found && (s.nodesP1+s.nodesP2) >= s.maxNodes {
		s.stop = true
		return false
	}

	for gm := 0; gm < NumG1Moves; gm++ {
		m := G1MoveToHTM[gm]
		f := int(m / 3)
		if skipFace(f, lastFace) {
			continue
		}
		s.p2Moves[depth] = m
		if s.searchPhase2(
			CPMove[cp][gm],
			UDEPMove[udep][gm],
			SlicePermMove[sp][gm],
			depth+1,
			maxDepth,
			f,
		) {
			return true
		}
		if s.stop {
			return false
		}
	}
	return false
}
