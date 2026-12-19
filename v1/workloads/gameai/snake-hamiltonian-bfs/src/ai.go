package main

type GameStats struct {
	Ticks          uint32
	ApplesEaten    uint32
	BfsShortcuts   uint32
	CycleFallbacks uint32
	TailChases     uint32
	FinalLength    uint32
	Collisions     uint32
}

type SnakeWorkspace struct {
	Grid       Grid
	Body       [MaxCells]int
	Occ        [MaxCells]bool
	SimBody    [MaxCells]int
	SimOcc     [MaxCells]bool
	BfsQueue   [MaxCells]int
	Parent     [MaxCells]int
	Visited    [MaxCells]bool
	PathBuf    [MaxCells]int
	FreeCells  [MaxCells]int
}

var gWS SnakeWorkspace

func splitmix64(state *uint64) uint64 {
	*state += 0x9e3779b97f4a7c15
	z := *state
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func spawnFood(g *Grid, occ *[MaxCells]bool, rng *uint64) int {
	nf := 0
	for i := 0; i < g.N; i++ {
		if !occ[i] {
			gWS.FreeCells[nf] = i
			nf++
		}
	}
	if nf == 0 {
		return -1
	}
	return gWS.FreeCells[int(splitmix64(rng)%uint64(nf))]
}

// bfsPath finds shortest path from start to goal avoiding occ (tailAllowed can be >= 0).
// Returns path length (number of steps) and fills gWS.PathBuf[0..pathLen-1].
func bfsPath(g *Grid, start, goal int, occ *[MaxCells]bool, allowGoal bool) int {
	for i := 0; i < g.N; i++ {
		gWS.Visited[i] = false
		gWS.Parent[i] = -1
	}
	qh, qt := 0, 0
	gWS.BfsQueue[qt] = start
	qt++
	gWS.Visited[start] = true

	found := false
	for qh < qt {
		cur := gWS.BfsQueue[qh]
		qh++
		if cur == goal {
			found = true
			break
		}
		cx, cy := cur%g.W, cur/g.W
		for d := 0; d < 4; d++ {
			nx, ny := cx+dx[d], cy+dy[d]
			if nx < 0 || nx >= g.W || ny < 0 || ny >= g.H {
				continue
			}
			nc := ny*g.W + nx
			if gWS.Visited[nc] {
				continue
			}
			if occ[nc] && !(allowGoal && nc == goal) {
				continue
			}
			gWS.Visited[nc] = true
			gWS.Parent[nc] = cur
			gWS.BfsQueue[qt] = nc
			qt++
		}
	}
	if !found {
		return 0
	}

	// Reconstruct path from start -> goal into PathBuf (first step at index 0)
	revLen := 0
	cur := goal
	for cur != start {
		gWS.PathBuf[revLen] = cur
		revLen++
		cur = gWS.Parent[cur]
	}
	for i := 0; i < revLen/2; i++ {
		gWS.PathBuf[i], gWS.PathBuf[revLen-1-i] = gWS.PathBuf[revLen-1-i], gWS.PathBuf[i]
	}
	return revLen
}

// isPathSafeToFood simulates moving the snake along PathBuf[0..pathLen-1] to food,
// grows by 1 at food, and checks whether the new head can still reach the new tail.
func isPathSafeToFood(g *Grid, length int, pathLen int) bool {
	if pathLen == 0 || length+1 >= g.N {
		return true
	}

	// Copy current snake body (index 0 = head, index length-1 = tail)
	for i := 0; i < length; i++ {
		gWS.SimBody[i] = gWS.Body[i]
	}
	simLen := length
	for step := 0; step < pathLen; step++ {
		nextHead := gWS.PathBuf[step]
		isEat := (step == pathLen-1)
		if isEat {
			for i := simLen; i > 0; i-- {
				gWS.SimBody[i] = gWS.SimBody[i-1]
			}
			gWS.SimBody[0] = nextHead
			simLen++
		} else {
			for i := simLen - 1; i > 0; i-- {
				gWS.SimBody[i] = gWS.SimBody[i-1]
			}
			gWS.SimBody[0] = nextHead
		}
	}

	for i := 0; i < g.N; i++ {
		gWS.SimOcc[i] = false
	}
	for i := 0; i < simLen; i++ {
		gWS.SimOcc[gWS.SimBody[i]] = true
	}

	newHead := gWS.SimBody[0]
	newTail := gWS.SimBody[simLen-1]

	// Check tail reachability from newHead (allow stepping into newTail)
	for i := 0; i < g.N; i++ {
		gWS.Visited[i] = false
	}
	qh, qt := 0, 0
	gWS.BfsQueue[qt] = newHead
	qt++
	gWS.Visited[newHead] = true

	for qh < qt {
		cur := gWS.BfsQueue[qh]
		qh++
		if cur == newTail {
			return true
		}
		cx, cy := cur%g.W, cur/g.W
		for d := 0; d < 4; d++ {
			nx, ny := cx+dx[d], cy+dy[d]
			if nx < 0 || nx >= g.W || ny < 0 || ny >= g.H {
				continue
			}
			nc := ny*g.W + nx
			if gWS.Visited[nc] {
				continue
			}
			if gWS.SimOcc[nc] && nc != newTail {
				continue
			}
			gWS.Visited[nc] = true
			gWS.BfsQueue[qt] = nc
			qt++
		}
	}
	return false
}

func distCW(g *Grid, a, b int) int {
	return (g.CycleOrder[b] - g.CycleOrder[a] + g.N) % g.N
}

func chooseNextMove(g *Grid, length int, food int, stats *GameStats) int {
	head := gWS.Body[0]
	tail := gWS.Body[length-1]

	// Empty-arc capacity ahead of head before reaching tail
	distToTail := distCW(g, head, tail)
	if distToTail == 0 {
		distToTail = g.N
	}
	distToFood := distCW(g, head, food)

	// 1. Try shortest BFS to food if snake isn't nearly filling the board
	if length < (g.N*7)/8 {
		pathLen := bfsPath(g, head, food, &gWS.Occ, false)
		if pathLen > 0 && isPathSafeToFood(g, length, pathLen) {
			nextStep := gWS.PathBuf[0]
			stepArc := distCW(g, head, nextStep)
			// Preserve Hamiltonian cyclic order: never overtake tail (and leave slack >= 1 unless reaching tail/food)
			if stepArc > 0 && stepArc < distToTail && stepArc <= distToFood {
				stats.BfsShortcuts++
				return nextStep
			}
		}
	}

	// 2. Also allow safe single-step greedy shortcut along the Hamiltonian arc toward food
	hx, hy := head%g.W, head/g.W
	bestStep := -1
	bestArc := 0
	for d := 0; d < 4; d++ {
		nx, ny := hx+dx[d], hy+dy[d]
		if nx < 0 || nx >= g.W || ny < 0 || ny >= g.H {
			continue
		}
		nc := ny*g.W + nx
		if gWS.Occ[nc] && nc != tail {
			continue
		}
		arc := distCW(g, head, nc)
		if arc > 0 && arc < distToTail && arc <= distToFood && arc > bestArc {
			// Verify tail remains reachable after taking this shortcut step
			if length < g.N-2 {
				bestArc = arc
				bestStep = nc
			}
		}
	}
	if bestStep >= 0 && bestStep != g.CycleNext[head] && length < (g.N*3)/4 {
		stats.TailChases++
		return bestStep
	}

	// 3. Follow Hamiltonian cycle next cell (guaranteed free by arc invariant)
	cycNext := g.CycleNext[head]
	if !gWS.Occ[cycNext] || cycNext == tail {
		stats.CycleFallbacks++
		return cycNext
	}

	// Emergency neighbor fallback
	for d := 0; d < 4; d++ {
		nx, ny := hx+dx[d], hy+dy[d]
		if nx < 0 || nx >= g.W || ny < 0 || ny >= g.H {
			continue
		}
		nc := ny*g.W + nx
		if !gWS.Occ[nc] || nc == tail {
			return nc
		}
	}
	return cycNext
}

func RunSnakeGame(w, h int, maxTicks uint32, seed uint64, hashOut *uint64) GameStats {
	g := &gWS.Grid
	var stats GameStats
	if !BuildHamiltonianGrid(w, h, g) {
		stats.Collisions = 999
		return stats
	}

	for i := 0; i < MaxCells; i++ {
		gWS.Occ[i] = false
	}

	// Initialize snake of length 3 along start of Hamiltonian cycle
	length := 3
	gWS.Body[0] = g.CycleNext[g.CycleNext[0]]
	gWS.Body[1] = g.CycleNext[0]
	gWS.Body[2] = 0
	for i := 0; i < length; i++ {
		gWS.Occ[gWS.Body[i]] = true
	}

	rng := seed
	food := spawnFood(g, &gWS.Occ, &rng)

	for tick := uint32(0); tick < maxTicks && food >= 0; tick++ {
		stats.Ticks++
		nextCell := chooseNextMove(g, length, food, &stats)

		tail := gWS.Body[length-1]
		ate := (nextCell == food)

		// Collision check (tail is vacated unless eating)
		if gWS.Occ[nextCell] && !(nextCell == tail && !ate) {
			stats.Collisions++
			break
		}

		if ate {
			for i := length; i > 0; i-- {
				gWS.Body[i] = gWS.Body[i-1]
			}
			gWS.Body[0] = nextCell
			gWS.Occ[nextCell] = true
			length++
			stats.ApplesEaten++
			*hashOut ^= uint64(nextCell) + uint64(tick)*0x9e3779b97f4a7c15
			*hashOut *= 1099511628211
			food = spawnFood(g, &gWS.Occ, &rng)
		} else {
			gWS.Occ[tail] = false
			for i := length - 1; i > 0; i-- {
				gWS.Body[i] = gWS.Body[i-1]
			}
			gWS.Body[0] = nextCell
			gWS.Occ[nextCell] = true
		}
	}

	stats.FinalLength = uint32(length)
	return stats
}
