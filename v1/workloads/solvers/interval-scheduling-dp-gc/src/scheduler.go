package main

import (
	"container/heap"
	"sort"
)

const MaxIntervals = 256

type Interval struct {
	Start  int32
	End    int32
	Weight int64
	ID     int32
}

type byEnd []Interval

func (a byEnd) Len() int { return len(a) }
func (a byEnd) Less(i, j int) bool {
	if a[i].End != a[j].End {
		return a[i].End < a[j].End
	}
	if a[i].Start != a[j].Start {
		return a[i].Start < a[j].Start
	}
	return a[i].ID < a[j].ID
}
func (a byEnd) Swap(i, j int) { a[i], a[j] = a[j], a[i] }

type byStart []Interval

func (a byStart) Len() int { return len(a) }
func (a byStart) Less(i, j int) bool {
	if a[i].Start != a[j].Start {
		return a[i].Start < a[j].Start
	}
	if a[i].End != a[j].End {
		return a[i].End < a[j].End
	}
	return a[i].ID < a[j].ID
}
func (a byStart) Swap(i, j int) { a[i], a[j] = a[j], a[i] }

type machineHeap struct {
	tracks []int32
	ends   *[MaxIntervals]int32
}

func (h machineHeap) Len() int { return len(h.tracks) }
func (h machineHeap) Less(i, j int) bool {
	ti, tj := h.tracks[i], h.tracks[j]
	if h.ends[ti] != h.ends[tj] {
		return h.ends[ti] < h.ends[tj]
	}
	return ti < tj
}
func (h machineHeap) Swap(i, j int) { h.tracks[i], h.tracks[j] = h.tracks[j], h.tracks[i] }
func (h *machineHeap) Push(x any)   { h.tracks = append(h.tracks, x.(int32)) }
func (h *machineHeap) Pop() any {
	n := len(h.tracks)
	x := h.tracks[n-1]
	h.tracks = h.tracks[:n-1]
	return x
}

type SchedulerWorkspace struct {
	Work      [MaxIntervals]Interval
	Sorted    [MaxIntervals]Interval
	Rem       [MaxIntervals]Interval
	RemMap    [MaxIntervals]int32
	Pred      [MaxIntervals]int32
	DP        [MaxIntervals + 1]int64
	Take      [MaxIntervals]bool
	Selected  [MaxIntervals]int32
	SelCount  int
	Used      [MaxIntervals]bool
	TrackOf   [MaxIntervals]int32
	Heap      machineHeap
	DP2       [65][65]int64
	TrackLast [MaxIntervals]int32
}

// WeightedIntervalDP computes the exact maximum-weight non-overlapping subset
// using end-time sorting + binary-search predecessor p(j) + bottom-up DP.
func (ws *SchedulerWorkspace) WeightedIntervalDP(src []Interval, n int) (int64, bool) {
	if n == 0 {
		ws.SelCount = 0
		return 0, true
	}
	copy(ws.Work[:n], src[:n])
	sort.Sort(byEnd(ws.Work[:n]))

	for j := 0; j < n; j++ {
		st := ws.Work[j].Start
		// Binary search for largest idx < j with Work[idx].End <= st
		pos := sort.Search(j, func(i int) bool {
			return ws.Work[i].End > st
		})
		ws.Pred[j] = int32(pos - 1)
	}

	ws.DP[0] = 0
	for j := 0; j < n; j++ {
		incl := ws.Work[j].Weight
		if p := ws.Pred[j]; p >= 0 {
			incl += ws.DP[p+1]
		}
		excl := ws.DP[j]
		if incl > excl {
			ws.DP[j+1] = incl
			ws.Take[j] = true
		} else {
			ws.DP[j+1] = excl
			ws.Take[j] = false
		}
	}

	// Reconstruct optimal selection and verify non-overlap + exact sum
	ws.SelCount = 0
	idx := n - 1
	var sumCheck int64
	for idx >= 0 {
		if ws.Take[idx] {
			ws.Selected[ws.SelCount] = int32(idx)
			ws.SelCount++
			sumCheck += ws.Work[idx].Weight
			idx = int(ws.Pred[idx])
		} else {
			idx--
		}
	}
	// Reverse Selected so it's in increasing end-time order
	for l, r := 0, ws.SelCount-1; l < r; l, r = l+1, r-1 {
		ws.Selected[l], ws.Selected[r] = ws.Selected[r], ws.Selected[l]
	}
	for k := 1; k < ws.SelCount; k++ {
		prev := ws.Work[ws.Selected[k-1]]
		cur := ws.Work[ws.Selected[k]]
		if prev.End > cur.Start {
			return 0, false
		}
	}
	if sumCheck != ws.DP[n] {
		return 0, false
	}
	return ws.DP[n], true
}

// MinMachineColoring partitions all intervals onto the minimum number of tracks
// using start-time sorting and a container/heap min-heap of machine finish times.
func (ws *SchedulerWorkspace) MinMachineColoring(src []Interval, n int) (int, bool) {
	if n == 0 {
		return 0, true
	}
	copy(ws.Work[:n], src[:n])
	sort.Sort(byStart(ws.Work[:n]))

	ws.Heap.tracks = ws.Heap.tracks[:0]
	ws.Heap.ends = &ws.TrackLast
	heap.Init(&ws.Heap)

	numTracks := 0
	for i := 0; i < n; i++ {
		iv := ws.Work[i]
		if ws.Heap.Len() > 0 && ws.TrackLast[ws.Heap.tracks[0]] <= iv.Start {
			t := heap.Pop(&ws.Heap).(int32)
			ws.TrackOf[i] = t
			ws.TrackLast[t] = iv.End
			heap.Push(&ws.Heap, t)
		} else {
			t := int32(numTracks)
			numTracks++
			ws.TrackOf[i] = t
			ws.TrackLast[t] = iv.End
			heap.Push(&ws.Heap, t)
		}
	}

	// Verify per-track non-overlap
	for t := 0; t < numTracks; t++ {
		ws.TrackLast[t] = -1 << 30
	}
	for i := 0; i < n; i++ {
		t := ws.TrackOf[i]
		if ws.Work[i].Start < ws.TrackLast[t] {
			return 0, false
		}
		ws.TrackLast[t] = ws.Work[i].End
	}
	return numTracks, true
}

// ExactTwoTrackDP computes the exact maximum-weight 2-machine schedule on up to 64 intervals.
// State DP2[i][j] (1-based, 0 = empty track) represents optimal weight using intervals <= max(i,j)
// with last interval on track A being i and last on track B being j.
func (ws *SchedulerWorkspace) ExactTwoTrackDP(src []Interval, n int) int64 {
	if n > 64 {
		n = 64
	}
	copy(ws.Work[:n], src[:n])
	sort.Sort(byEnd(ws.Work[:n]))

	for j := 0; j < n; j++ {
		st := ws.Work[j].Start
		pos := sort.Search(j, func(i int) bool {
			return ws.Work[i].End > st
		})
		ws.Pred[j] = int32(pos) // 1-based predecessor index (0 means none)
	}

	for i := 0; i <= n; i++ {
		for j := 0; j <= n; j++ {
			ws.DP2[i][j] = 0
		}
	}

	var best int64
	for k := 1; k <= n; k++ {
		w := ws.Work[k-1].Weight
		p := int(ws.Pred[k-1])
		// Carry forward previous states into k
		for other := 0; other < k; other++ {
			if ws.DP2[k-1][other] > ws.DP2[k][other] {
				ws.DP2[k][other] = ws.DP2[k-1][other]
			}
			// Place interval k on track A: previous track A end must be <= p
			var bestPred int64
			for a := 0; a <= p; a++ {
				if ws.DP2[a][other] > bestPred {
					bestPred = ws.DP2[a][other]
				}
			}
			cand := bestPred + w
			if cand > ws.DP2[k][other] {
				ws.DP2[k][other] = cand
			}
			ws.DP2[other][k] = ws.DP2[k][other]
			if ws.DP2[k][other] > best {
				best = ws.DP2[k][other]
			}
		}
	}
	return best
}

// KTrackPeelingDP greedily extracts k non-overlapping tracks by iterating
// exact WeightedIntervalDP k times over remaining intervals.
func (ws *SchedulerWorkspace) KTrackPeelingDP(src []Interval, n, k int) (int64, int, bool) {
	copy(ws.Sorted[:n], src[:n])
	sort.Sort(byEnd(ws.Sorted[:n]))

	for i := 0; i < n; i++ {
		ws.Used[i] = false
	}

	var totalWeight int64
	totalPicked := 0

	for track := 0; track < k; track++ {
		m := 0
		for i := 0; i < n; i++ {
			if !ws.Used[i] {
				ws.Rem[m] = ws.Sorted[i]
				ws.RemMap[m] = int32(i)
				m++
			}
		}
		if m == 0 {
			break
		}
		w, ok := ws.WeightedIntervalDP(ws.Rem[:m], m)
		if !ok {
			return 0, 0, false
		}
		totalWeight += w
		// Rem is already sorted by End, so Selected indices map directly via RemMap
		for s := 0; s < ws.SelCount; s++ {
			origIdx := ws.RemMap[ws.Selected[s]]
			ws.Used[origIdx] = true
			totalPicked++
		}
	}
	return totalWeight, totalPicked, true
}
