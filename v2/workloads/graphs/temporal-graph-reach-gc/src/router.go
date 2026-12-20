package main

import (
	"encoding/binary"
	"hash/crc32"
)

var (
	gEat      [MaxNodes]int32
	gLdt      [MaxNodes]int32
	gMinDur   [MaxNodes]int32
	gMinHops  [MaxNodes]int32
	gHeadPair [MaxNodes]int32
	gPairs    [MaxPairs]FrontierPair
	gPairUsed int32
	gSerBuf   [MaxNodes * 16]byte
)

func resetTemporalTables() {
	for i := 0; i < MaxNodes; i++ {
		gEat[i] = InfTime
		gLdt[i] = -1
		gMinDur[i] = InfTime
		gMinHops[i] = InfTime
		gHeadPair[i] = -1
	}
	gPairUsed = 0
}

// Single linear scan over time-sorted contacts: earliest-arrival + minimum-hop tables
func runEarliestArrival(src uint16, tAlpha, tOmega int32) {
	for i := 0; i < gNumNodes; i++ {
		gEat[i] = InfTime
		gMinHops[i] = InfTime
	}
	gEat[src] = tAlpha
	gMinHops[src] = 0

	for i := 0; i < gNumContacts; i++ {
		e := gContacts[i]
		if e.T > tOmega {
			break
		}
		if e.T < tAlpha {
			continue
		}
		arr := e.T + e.Dt
		if arr > tOmega {
			continue
		}
		if gEat[e.U] <= e.T {
			if arr < gEat[e.V] {
				gEat[e.V] = arr
			}
			candHops := gMinHops[e.U] + 1
			if candHops < gMinHops[e.V] {
				gMinHops[e.V] = candHops
			}
		}
	}
}

// Single reverse linear scan over arrival-desc sorted contacts: latest-departure table
func runLatestDeparture(dst uint16, tAlpha, tOmega int32) {
	for i := 0; i < gNumNodes; i++ {
		gLdt[i] = -1
	}
	gLdt[dst] = tOmega

	for i := 0; i < gNumContacts; i++ {
		e := gContacts[i]
		arr := e.T + e.Dt
		if arr < tAlpha {
			break
		}
		if e.T < tAlpha || arr > tOmega {
			continue
		}
		if gLdt[e.V] >= arr && e.T > gLdt[e.U] {
			gLdt[e.U] = e.T
		}
	}
}

// Insert (dep, arr) into vertex v's strictly increasing Pareto frontier (dep asc, arr asc)
func insertFrontier(v uint16, dep, arr int32) {
	head := gHeadPair[v]
	var prev int32 = -1
	cur := head

	// Walk list keeping strictly increasing Dep and strictly increasing Arr
	for cur != -1 {
		p := gPairs[cur]
		if p.Dep > dep {
			break
		}
		if p.Dep == dep {
			if p.Arr <= arr {
				return // existing pair dominates or equals new pair
			}
			// New pair has strictly smaller Arr for same Dep: replace in place
			gPairs[cur].Arr = arr
			// Prune subsequent pairs with Arr >= arr
			nxt := gPairs[cur].Next
			for nxt != -1 && gPairs[nxt].Arr >= arr {
				nxt = gPairs[nxt].Next
			}
			gPairs[cur].Next = nxt
			return
		}
		prev = cur
		cur = p.Next
	}

	// Check if previous pair (with smaller Dep) already has smaller or equal Arr?
	// Note: smaller Dep with smaller Arr does NOT dominate larger Dep with larger Arr!
	// Wait: larger Dep with smaller/equal Arr dominates smaller Dep with larger Arr!
	// Check if `cur` (which has Dep > dep) has Arr <= arr -> then `cur` dominates `(dep, arr)`!
	if cur != -1 && gPairs[cur].Arr <= arr {
		return
	}

	if gPairUsed >= MaxPairs {
		return
	}
	nid := gPairUsed
	gPairUsed++
	gPairs[nid] = FrontierPair{Dep: dep, Arr: arr, Next: cur}

	// Remove any predecessors (Dep < dep) that have Arr >= arr (dominated by new larger Dep, smaller/equal Arr)
	// Walk from head to rebuild clean chain up to prev
	if prev == -1 {
		gHeadPair[v] = nid
	} else {
		// Prune dominated predecessors from head..prev
		var cleanHead int32 = -1
		var cleanTail int32 = -1
		walk := head
		for walk != cur {
			nxt := gPairs[walk].Next
			if gPairs[walk].Arr < arr {
				if cleanHead == -1 {
					cleanHead = walk
				} else {
					gPairs[cleanTail].Next = walk
				}
				cleanTail = walk
			}
			walk = nxt
		}
		if cleanHead == -1 {
			gHeadPair[v] = nid
		} else {
			gPairs[cleanTail].Next = nid
			gHeadPair[v] = cleanHead
		}
	}
}

// Single linear scan over time-sorted contacts: minimum-duration (fastest) paths
func runFastestPaths(src uint16, tAlpha, tOmega int32) {
	gPairUsed = 0
	for i := 0; i < gNumNodes; i++ {
		gMinDur[i] = InfTime
		gHeadPair[i] = -1
	}
	gMinDur[src] = 0

	for i := 0; i < gNumContacts; i++ {
		e := gContacts[i]
		if e.T > tOmega {
			break
		}
		if e.T < tAlpha {
			continue
		}
		arr := e.T + e.Dt
		if arr > tOmega {
			continue
		}

		var bestDep int32 = -1
		if e.U == src {
			bestDep = e.T
		} else {
			cur := gHeadPair[e.U]
			for cur != -1 {
				p := gPairs[cur]
				if p.Arr <= e.T {
					bestDep = p.Dep
				} else {
					break
				}
				cur = p.Next
			}
		}

		if bestDep >= 0 {
			insertFrontier(e.V, bestDep, arr)
			dur := arr - bestDep
			if dur < gMinDur[e.V] {
				gMinDur[e.V] = dur
			}
		}
	}
}

func summarizeTemporalTables() TemporalStats {
	var st TemporalStats
	off := 0
	for i := 0; i < gNumNodes; i++ {
		if gEat[i] < InfTime {
			st.ReachCount++
			st.ArrSum += int64(gEat[i])
		}
		if gLdt[i] >= 0 {
			st.LatestDepSum += int64(gLdt[i])
		}
		if gMinDur[i] < InfTime {
			st.MinDurSum += int64(gMinDur[i])
		}
		if gMinHops[i] < InfTime {
			st.ShortestHops += uint32(gMinHops[i])
		}
		binary.LittleEndian.PutUint32(gSerBuf[off:off+4], uint32(gEat[i]))
		binary.LittleEndian.PutUint32(gSerBuf[off+4:off+8], uint32(gLdt[i]))
		binary.LittleEndian.PutUint32(gSerBuf[off+8:off+12], uint32(gMinDur[i]))
		binary.LittleEndian.PutUint32(gSerBuf[off+12:off+16], uint32(gMinHops[i]))
		off += 16
	}
	st.TableCRC32 = crc32.ChecksumIEEE(gSerBuf[:off])
	if st.ReachCount > 0 {
		avgArr := float64(st.ArrSum) / float64(st.ReachCount)
		avgDur := float64(st.MinDurSum) / float64(st.ReachCount)
		st.AvgLatencyQ16 = uint32(avgArr * 65536.0)
		st.AvgMinDurQ16 = uint32(avgDur * 65536.0)
	}
	return st
}
