package main

// TwoOptRoute improves a single route in-place via intra-route 2-opt segment reversals.
func TwoOptRoute(inst *CVRPInstance, rt *Route) int32 {
	if rt.Len < 3 {
		return 0
	}
	moves := int32(0)
	improved := true
	for improved {
		improved = false
		n := rt.Len
		for i := int32(0); i < n-1; i++ {
			uPrev := int32(0)
			if i > 0 {
				uPrev = rt.Nodes[i-1]
			}
			u := rt.Nodes[i]
			for j := i + 1; j < n; j++ {
				v := rt.Nodes[j]
				vNext := int32(0)
				if j+1 < n {
					vNext = rt.Nodes[j+1]
				}
				oldDist := inst.dist(uPrev, u) + inst.dist(v, vNext)
				newDist := inst.dist(uPrev, v) + inst.dist(u, vNext)
				if newDist < oldDist-1e-7 {
					// Reverse segment [i..j]
					l, r := i, j
					for l < r {
						rt.Nodes[l], rt.Nodes[r] = rt.Nodes[r], rt.Nodes[l]
						l++
						r--
					}
					rt.Cost += newDist - oldDist
					u = rt.Nodes[i]
					moves++
					improved = true
				}
			}
		}
	}
	return moves
}

// OrOptRoute relocates single customers within a route to better positions.
func OrOptRoute(inst *CVRPInstance, rt *Route) int32 {
	if rt.Len < 3 {
		return 0
	}
	moves := int32(0)
	improved := true
	for improved {
		improved = false
		n := rt.Len
		for i := int32(0); i < n; i++ {
			c := rt.Nodes[i]
			prevI := int32(0)
			if i > 0 {
				prevI = rt.Nodes[i-1]
			}
			nextI := int32(0)
			if i+1 < n {
				nextI = rt.Nodes[i+1]
			}
			remDelta := inst.dist(prevI, nextI) - inst.dist(prevI, c) - inst.dist(c, nextI)

			bestPos := int32(-1)
			bestGain := -1e-7
			for j := int32(0); j < n; j++ {
				if j == i || j == i-1 {
					continue
				}
				a := rt.Nodes[j]
				b := int32(0)
				if j+1 < n {
					b = rt.Nodes[j+1]
				}
				insDelta := inst.dist(a, c) + inst.dist(c, b) - inst.dist(a, b)
				if remDelta+insDelta < bestGain {
					bestGain = remDelta + insDelta
					bestPos = j
				}
			}
			// Also test inserting at position 0 (after depot)
			if i > 0 {
				insDelta := inst.dist(0, c) + inst.dist(c, rt.Nodes[0]) - inst.dist(0, rt.Nodes[0])
				if remDelta+insDelta < bestGain {
					bestGain = remDelta + insDelta
					bestPos = -2 // sentinel for front
				}
			}

			if bestPos != -1 {
				// Remove c from index i
				for k := i; k < n-1; k++ {
					rt.Nodes[k] = rt.Nodes[k+1]
				}
				// Target insertion index in the (n-1)-length array
				insIdx := int32(0)
				if bestPos >= 0 {
					if bestPos < i {
						insIdx = bestPos + 1
					} else {
						insIdx = bestPos
					}
				}
				for k := n - 1; k > insIdx; k-- {
					rt.Nodes[k] = rt.Nodes[k-1]
				}
				rt.Nodes[insIdx] = c
				rt.Cost += bestGain
				moves++
				improved = true
				break
			}
		}
	}
	return moves
}

// LocalSearchPolish applies intra-route (2-opt, Or-opt) and inter-route (Relocate, Swap)
// improvement sweeps until a local optimum (or pass cap) is reached.
func LocalSearchPolish(ws *VRPWorkspace, sol *Solution, maxPasses int32) int32 {
	inst := &ws.Inst
	totalMoves := int32(0)

	for pass := int32(0); pass < maxPasses; pass++ {
		passMoves := int32(0)

		// 1. Intra-route 2-opt + Or-opt
		for r := int32(0); r < sol.NumRoutes; r++ {
			m1 := TwoOptRoute(inst, &sol.Routes[r])
			m2 := OrOptRoute(inst, &sol.Routes[r])
			passMoves += m1 + m2
		}

		// 2. Inter-route 1-0 Relocate
		relocMoves := interRouteRelocate(inst, sol)
		passMoves += relocMoves

		// 3. Inter-route 1-1 Swap
		swapMoves := interRouteSwap(inst, sol)
		passMoves += swapMoves

		totalMoves += passMoves
		if passMoves == 0 {
			break
		}
	}

	sol.RecomputeAll(inst)
	ws.Stats.LocalSearchMoves += totalMoves
	return totalMoves
}

func interRouteRelocate(inst *CVRPInstance, sol *Solution) int32 {
	moves := int32(0)
	capLim := inst.Capacity

	for r1 := int32(0); r1 < sol.NumRoutes; r1++ {
		rt1 := &sol.Routes[r1]
		for i := int32(0); i < rt1.Len; i++ {
			c := rt1.Nodes[i]
			dem := inst.Customers[c].Demand
			prev1 := int32(0)
			if i > 0 {
				prev1 = rt1.Nodes[i-1]
			}
			next1 := int32(0)
			if i+1 < rt1.Len {
				next1 = rt1.Nodes[i+1]
			}
			remDelta := inst.dist(prev1, next1) - inst.dist(prev1, c) - inst.dist(c, next1)

			bestR2 := int32(-1)
			bestPos := int32(-1)
			bestDelta := -1e-7

			for r2 := int32(0); r2 < sol.NumRoutes; r2++ {
				if r2 == r1 {
					continue
				}
				rt2 := &sol.Routes[r2]
				if rt2.Load+dem > capLim || rt2.Len >= MaxRouteLen {
					continue
				}
				for pos := int32(0); pos <= rt2.Len; pos++ {
					a := int32(0)
					if pos > 0 {
						a = rt2.Nodes[pos-1]
					}
					b := int32(0)
					if pos < rt2.Len {
						b = rt2.Nodes[pos]
					}
					insDelta := inst.dist(a, c) + inst.dist(c, b) - inst.dist(a, b)
					if remDelta+insDelta < bestDelta {
						bestDelta = remDelta + insDelta
						bestR2 = r2
						bestPos = pos
					}
				}
			}

			if bestR2 >= 0 {
				// Execute relocate c: rt1[i] -> rt2[bestPos]
				for k := i; k < rt1.Len-1; k++ {
					rt1.Nodes[k] = rt1.Nodes[k+1]
				}
				rt1.Len--
				rt1.Load -= dem

				rt2 := &sol.Routes[bestR2]
				for k := rt2.Len; k > bestPos; k-- {
					rt2.Nodes[k] = rt2.Nodes[k-1]
				}
				rt2.Nodes[bestPos] = c
				rt2.Len++
				rt2.Load += dem

				moves++
				i-- // re-check index i in rt1
			}
		}
	}
	return moves
}

func interRouteSwap(inst *CVRPInstance, sol *Solution) int32 {
	moves := int32(0)
	capLim := inst.Capacity

	for r1 := int32(0); r1 < sol.NumRoutes; r1++ {
		rt1 := &sol.Routes[r1]
		for r2 := r1 + 1; r2 < sol.NumRoutes; r2++ {
			rt2 := &sol.Routes[r2]
			for i := int32(0); i < rt1.Len; i++ {
				u := rt1.Nodes[i]
				du := inst.Customers[u].Demand
				p1 := int32(0)
				if i > 0 {
					p1 = rt1.Nodes[i-1]
				}
				n1 := int32(0)
				if i+1 < rt1.Len {
					n1 = rt1.Nodes[i+1]
				}
				old1 := inst.dist(p1, u) + inst.dist(u, n1)

				for j := int32(0); j < rt2.Len; j++ {
					v := rt2.Nodes[j]
					dv := inst.Customers[v].Demand
					if rt1.Load-du+dv > capLim || rt2.Load-dv+du > capLim {
						continue
					}
					p2 := int32(0)
					if j > 0 {
						p2 = rt2.Nodes[j-1]
					}
					n2 := int32(0)
					if j+1 < rt2.Len {
						n2 = rt2.Nodes[j+1]
					}
					old2 := inst.dist(p2, v) + inst.dist(v, n2)
					new1 := inst.dist(p1, v) + inst.dist(v, n1)
					new2 := inst.dist(p2, u) + inst.dist(u, n2)

					if (new1+new2)-(old1+old2) < -1e-7 {
						rt1.Nodes[i] = v
						rt2.Nodes[j] = u
						rt1.Load = rt1.Load - du + dv
						rt2.Load = rt2.Load - dv + du
						u = v
						du = dv
						old1 = new1
						moves++
					}
				}
			}
		}
	}
	return moves
}
