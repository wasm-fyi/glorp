package main

const InfPos int32 = 0x3FFFFFFF

// SpillSlotMap assigns non-interfering stack spill slots by tracking slot end positions.
type SpillSlotMap struct {
	slotEnd  [MaxSpillSlots]int32
	numSlots int
}

func (m *SpillSlotMap) Reset() {
	m.numSlots = 0
}

func (m *SpillSlotMap) AllocSlot(start, end int32) int32 {
	for i := 0; i < m.numSlots; i++ {
		if m.slotEnd[i] <= start {
			m.slotEnd[i] = end
			return int32(i)
		}
	}
	if m.numSlots >= MaxSpillSlots {
		return MaxSpillSlots - 1
	}
	id := int32(m.numSlots)
	m.slotEnd[m.numSlots] = end
	m.numSlots++
	return id
}

type AllocStats struct {
	AssignedRegs int
	Spills       int
	Splits       int
	SpillSlots   int
	Valid        bool
}

type Allocator struct {
	Intervals    [MaxIntervals]Interval
	NumIntervals int
	Fixed        [MaxPhysRegs]Interval

	Unhandled    [MaxIntervals]int32
	NumUnhandled int
	Active       [MaxIntervals]int32
	NumActive    int
	Inactive     [MaxIntervals]int32
	NumInactive  int
	Handled      [MaxIntervals]int32
	NumHandled   int

	Spills SpillSlotMap
	K      int
}

func (a *Allocator) lessUnhandled(i, j int) bool {
	ai := &a.Intervals[a.Unhandled[i]]
	bi := &a.Intervals[a.Unhandled[j]]
	if ai.Start() != bi.Start() {
		return ai.Start() < bi.Start()
	}
	if ai.VReg != bi.VReg {
		return ai.VReg < bi.VReg
	}
	return ai.ID < bi.ID
}

func (a *Allocator) sortUnhandled() {
	// Quicksort over a.Unhandled[:a.NumUnhandled] with insertion sort for small partitions
	a.qsortUnhandled(0, a.NumUnhandled-1)
}

func (a *Allocator) qsortUnhandled(lo, hi int) {
	if hi-lo <= 16 {
		for i := lo + 1; i <= hi; i++ {
			key := a.Unhandled[i]
			kIv := &a.Intervals[key]
			j := i - 1
			for j >= lo {
				jIv := &a.Intervals[a.Unhandled[j]]
				if jIv.Start() < kIv.Start() ||
					(jIv.Start() == kIv.Start() && (jIv.VReg < kIv.VReg || (jIv.VReg == kIv.VReg && jIv.ID < kIv.ID))) {
					break
				}
				a.Unhandled[j+1] = a.Unhandled[j]
				j--
			}
			a.Unhandled[j+1] = key
		}
		return
	}
	mid := lo + (hi-lo)/2
	if a.lessUnhandled(mid, lo) {
		a.Unhandled[lo], a.Unhandled[mid] = a.Unhandled[mid], a.Unhandled[lo]
	}
	if a.lessUnhandled(hi, lo) {
		a.Unhandled[lo], a.Unhandled[hi] = a.Unhandled[hi], a.Unhandled[lo]
	}
	if a.lessUnhandled(hi, mid) {
		a.Unhandled[mid], a.Unhandled[hi] = a.Unhandled[hi], a.Unhandled[mid]
	}
	a.Unhandled[mid], a.Unhandled[hi-1] = a.Unhandled[hi-1], a.Unhandled[mid]
	pivIdx := hi - 1
	pIv := &a.Intervals[a.Unhandled[pivIdx]]

	i := lo
	j := hi - 1
	for {
		for {
			i++
			ii := &a.Intervals[a.Unhandled[i]]
			if !(ii.Start() < pIv.Start() ||
				(ii.Start() == pIv.Start() && (ii.VReg < pIv.VReg || (ii.VReg == pIv.VReg && ii.ID < pIv.ID)))) {
				break
			}
		}
		for {
			j--
			if j <= lo {
				break
			}
			ji := &a.Intervals[a.Unhandled[j]]
			if ji.Start() < pIv.Start() ||
				(ji.Start() == pIv.Start() && (ji.VReg < pIv.VReg || (ji.VReg == pIv.VReg && ji.ID <= pIv.ID))) {
				break
			}
		}
		if i >= j {
			break
		}
		a.Unhandled[i], a.Unhandled[j] = a.Unhandled[j], a.Unhandled[i]
	}
	a.Unhandled[i], a.Unhandled[pivIdx] = a.Unhandled[pivIdx], a.Unhandled[i]
	a.qsortUnhandled(lo, i-1)
	a.qsortUnhandled(i+1, hi)
}

// Unhandled is sorted in DESCENDING start order? Wait: popping from front shifts, or we can keep
// Unhandled sorted in DESCENDING order and pop from tail in O(1)!
// Actually, let's sort ascending and pop from tail by reversing once, or just keep descending!
// Keeping Unhandled sorted in DESCENDING Start order lets us pop from tail in O(1) and insert in O(k) near tail!
func (a *Allocator) reverseUnhandled() {
	for l, r := 0, a.NumUnhandled-1; l < r; l, r = l+1, r-1 {
		a.Unhandled[l], a.Unhandled[r] = a.Unhandled[r], a.Unhandled[l]
	}
}

func (a *Allocator) insertUnhandledDesc(id int32) {
	if a.NumUnhandled >= MaxIntervals {
		return
	}
	st := a.Intervals[id].Start()
	n := a.NumUnhandled
	a.Unhandled[n] = id
	a.NumUnhandled = n + 1
	// Keep descending order so smallest Start is at NumUnhandled - 1 (popped from back)
	for i := n; i > 0; i-- {
		prev := &a.Intervals[a.Unhandled[i-1]]
		if prev.Start() > st || (prev.Start() == st && prev.ID > id) {
			break
		}
		a.Unhandled[i], a.Unhandled[i-1] = a.Unhandled[i-1], a.Unhandled[i]
	}
}

func (a *Allocator) splitInterval(id int32, splitPos int32) int32 {
	if a.NumIntervals >= MaxIntervals {
		return -1
	}
	orig := &a.Intervals[id]
	if splitPos <= orig.Start() {
		splitPos = orig.Start() + 1
	}
	if splitPos >= orig.End() {
		return -1
	}

	childID := int32(a.NumIntervals)
	parentID := orig.ParentID
	if parentID < 0 {
		parentID = orig.ID
	}
	child := &a.Intervals[childID]
	child.Reset(childID, orig.VReg, false, -1)
	child.ParentID = parentID

	wHead := 0
	for i := 0; i < orig.NumRanges; i++ {
		r := orig.Ranges[i]
		if r.To <= splitPos {
			orig.Ranges[wHead] = r
			wHead++
		} else if r.From >= splitPos {
			if child.NumRanges < MaxRanges {
				child.Ranges[child.NumRanges] = r
				child.NumRanges++
			}
		} else {
			orig.Ranges[wHead] = LiveRange{From: r.From, To: splitPos}
			wHead++
			if child.NumRanges < MaxRanges {
				child.Ranges[child.NumRanges] = LiveRange{From: splitPos, To: r.To}
				child.NumRanges++
			}
		}
	}
	orig.NumRanges = wHead

	wUses := 0
	for i := 0; i < orig.NumUses; i++ {
		u := orig.Uses[i]
		if u.Pos < splitPos {
			orig.Uses[wUses] = u
			wUses++
		} else if child.NumUses < MaxUses {
			child.Uses[child.NumUses] = u
			child.NumUses++
		}
	}
	orig.NumUses = wUses

	if child.NumRanges == 0 {
		return -1
	}
	a.NumIntervals++
	return childID
}

func (a *Allocator) assignSpill(id int32) {
	iv := &a.Intervals[id]
	iv.PhysReg = -1
	iv.SpillSlot = a.Spills.AllocSlot(iv.Start(), iv.End())
}

func (a *Allocator) pushHandled(id int32) {
	if a.NumHandled < MaxIntervals {
		a.Handled[a.NumHandled] = id
		a.NumHandled++
	}
}

func (a *Allocator) tryAllocateFreeReg(curID int32, stats *AllocStats) bool {
	var freeUntilPos [MaxPhysRegs]int32
	for r := 0; r < a.K; r++ {
		freeUntilPos[r] = InfPos
	}

	cur := &a.Intervals[curID]

	for i := 0; i < a.NumActive; i++ {
		other := &a.Intervals[a.Active[i]]
		if other.PhysReg >= 0 && int(other.PhysReg) < a.K {
			freeUntilPos[other.PhysReg] = 0
		}
	}

	for i := 0; i < a.NumInactive; i++ {
		other := &a.Intervals[a.Inactive[i]]
		if other.PhysReg >= 0 && int(other.PhysReg) < a.K {
			if pos, ok := cur.NextIntersection(other); ok {
				if pos < freeUntilPos[other.PhysReg] {
					freeUntilPos[other.PhysReg] = pos
				}
			}
		}
	}

	for r := 0; r < a.K; r++ {
		if a.Fixed[r].NumRanges > 0 {
			if pos, ok := cur.NextIntersection(&a.Fixed[r]); ok {
				if pos < freeUntilPos[r] {
					freeUntilPos[r] = pos
				}
			}
		}
	}

	bestReg := 0
	for r := 1; r < a.K; r++ {
		if freeUntilPos[r] > freeUntilPos[bestReg] {
			bestReg = r
		}
	}

	if freeUntilPos[bestReg] <= cur.Start() {
		return false
	}

	cur.PhysReg = int32(bestReg)
	cur.SpillSlot = -1
	stats.AssignedRegs++

	if freeUntilPos[bestReg] < cur.End() {
		splitPos := freeUntilPos[bestReg]
		if holePos, ok := cur.FindHoleInRange(cur.Start(), freeUntilPos[bestReg]); ok {
			splitPos = holePos
		}
		if childID := a.splitInterval(curID, splitPos); childID >= 0 {
			stats.Splits++
			a.insertUnhandledDesc(childID)
		}
	}

	return true
}

func (a *Allocator) allocateBlockedReg(curID int32, stats *AllocStats) {
	var nextUsePos [MaxPhysRegs]int32
	var blockPos [MaxPhysRegs]int32
	for r := 0; r < a.K; r++ {
		nextUsePos[r] = InfPos
		blockPos[r] = InfPos
	}

	cur := &a.Intervals[curID]
	pos := cur.Start()

	for i := 0; i < a.NumActive; i++ {
		other := &a.Intervals[a.Active[i]]
		r := int(other.PhysReg)
		if r >= 0 && r < a.K {
			if u, ok := other.NextUseAfter(pos, false); ok {
				if u < nextUsePos[r] {
					nextUsePos[r] = u
				}
			}
		}
	}

	for i := 0; i < a.NumInactive; i++ {
		other := &a.Intervals[a.Inactive[i]]
		r := int(other.PhysReg)
		if r >= 0 && r < a.K {
			if _, ok := cur.NextIntersection(other); ok {
				if u, uok := other.NextUseAfter(pos, false); uok {
					if u < nextUsePos[r] {
						nextUsePos[r] = u
					}
				}
			}
		}
	}

	for r := 0; r < a.K; r++ {
		if a.Fixed[r].NumRanges > 0 {
			if p, ok := cur.NextIntersection(&a.Fixed[r]); ok {
				blockPos[r] = p
				if p < nextUsePos[r] {
					nextUsePos[r] = p
				}
			}
		}
	}

	bestReg := 0
	for r := 1; r < a.K; r++ {
		if nextUsePos[r] > nextUsePos[bestReg] {
			bestReg = r
		}
	}

	curFirstUse := InfPos
	if u, ok := cur.NextUseAfter(pos, false); ok {
		curFirstUse = u
	}

	if curFirstUse >= nextUsePos[bestReg] || blockPos[bestReg] <= pos {
		a.assignSpill(curID)
		stats.Spills++
		if u, ok := cur.NextUseAfter(pos+1, true); ok && u > pos && u < cur.End() {
			if childID := a.splitInterval(curID, u); childID >= 0 {
				stats.Splits++
				a.insertUnhandledDesc(childID)
			}
		}
		return
	}

	cur.PhysReg = int32(bestReg)
	cur.SpillSlot = -1
	stats.AssignedRegs++
	if blockPos[bestReg] < cur.End() {
		if childID := a.splitInterval(curID, blockPos[bestReg]); childID >= 0 {
			stats.Splits++
			a.insertUnhandledDesc(childID)
		}
	}

	w := 0
	for i := 0; i < a.NumActive; i++ {
		aid := a.Active[i]
		other := &a.Intervals[aid]
		if int(other.PhysReg) == bestReg {
			if other.Start() < pos {
				spillChild := a.splitInterval(aid, pos)
				if spillChild >= 0 {
					stats.Splits++
					a.assignSpill(spillChild)
					stats.Spills++
					if u, ok := a.Intervals[spillChild].NextUseAfter(pos+1, true); ok && u < a.Intervals[spillChild].End() {
						if reloadChild := a.splitInterval(spillChild, u); reloadChild >= 0 {
							stats.Splits++
							a.insertUnhandledDesc(reloadChild)
						}
					}
					a.pushHandled(spillChild)
				}
				a.pushHandled(aid)
			} else {
				a.assignSpill(aid)
				stats.Spills++
				if u, ok := other.NextUseAfter(pos+1, true); ok && u < other.End() {
					if reloadChild := a.splitInterval(aid, u); reloadChild >= 0 {
						stats.Splits++
						a.insertUnhandledDesc(reloadChild)
					}
				}
				a.pushHandled(aid)
			}
		} else {
			a.Active[w] = aid
			w++
		}
	}
	a.NumActive = w

	w = 0
	for i := 0; i < a.NumInactive; i++ {
		iid := a.Inactive[i]
		other := &a.Intervals[iid]
		if int(other.PhysReg) == bestReg {
			if _, ok := a.Intervals[curID].NextIntersection(other); ok {
				spillChild := a.splitInterval(iid, pos)
				if spillChild >= 0 {
					stats.Splits++
					a.assignSpill(spillChild)
					stats.Spills++
					if u, uok := a.Intervals[spillChild].NextUseAfter(pos+1, true); uok && u < a.Intervals[spillChild].End() {
						if reloadChild := a.splitInterval(spillChild, u); reloadChild >= 0 {
							stats.Splits++
							a.insertUnhandledDesc(reloadChild)
						}
					}
					a.pushHandled(spillChild)
				}
				a.pushHandled(iid)
				continue
			}
		}
		a.Inactive[w] = iid
		w++
	}
	a.NumInactive = w
}

func (a *Allocator) Run(k int) AllocStats {
	a.K = k
	a.NumUnhandled = 0
	a.NumActive = 0
	a.NumInactive = 0
	a.NumHandled = 0
	a.Spills.Reset()

	var stats AllocStats
	for i := 0; i < a.NumIntervals; i++ {
		if a.Intervals[i].NumRanges > 0 {
			a.Unhandled[a.NumUnhandled] = int32(i)
			a.NumUnhandled++
		}
	}

	if a.NumUnhandled > 1 {
		a.sortUnhandled()
		a.reverseUnhandled()
	}

	for a.NumUnhandled > 0 {
		a.NumUnhandled--
		curID := a.Unhandled[a.NumUnhandled]
		pos := a.Intervals[curID].Start()

		wAct := 0
		for i := 0; i < a.NumActive; i++ {
			id := a.Active[i]
			iv := &a.Intervals[id]
			if iv.End() <= pos {
				a.pushHandled(id)
			} else if !iv.Covers(pos) {
				if a.NumInactive < MaxIntervals {
					a.Inactive[a.NumInactive] = id
					a.NumInactive++
				}
			} else {
				a.Active[wAct] = id
				wAct++
			}
		}
		a.NumActive = wAct

		wInact := 0
		for i := 0; i < a.NumInactive; i++ {
			id := a.Inactive[i]
			iv := &a.Intervals[id]
			if iv.End() <= pos {
				a.pushHandled(id)
			} else if iv.Covers(pos) {
				if a.NumActive < MaxIntervals {
					a.Active[a.NumActive] = id
					a.NumActive++
				}
			} else {
				a.Inactive[wInact] = id
				wInact++
			}
		}
		a.NumInactive = wInact

		if !a.tryAllocateFreeReg(curID, &stats) {
			a.allocateBlockedReg(curID, &stats)
		}

		if a.Intervals[curID].PhysReg >= 0 {
			if a.NumActive < MaxIntervals {
				a.Active[a.NumActive] = curID
				a.NumActive++
			}
		} else {
			a.pushHandled(curID)
		}
	}

	stats.SpillSlots = a.Spills.numSlots
	stats.Valid = a.VerifyAllocation()
	return stats
}

func (a *Allocator) VerifyAllocation() bool {
	for i := 0; i < a.NumIntervals; i++ {
		iv := &a.Intervals[i]
		if iv.NumRanges == 0 {
			continue
		}
		if iv.PhysReg >= 0 {
			if int(iv.PhysReg) >= a.K || iv.SpillSlot >= 0 {
				return false
			}
			if _, hit := iv.NextIntersection(&a.Fixed[iv.PhysReg]); hit {
				return false
			}
		} else if iv.SpillSlot < 0 {
			return false
		}
	}

	for i := 0; i < a.NumIntervals; i++ {
		aIv := &a.Intervals[i]
		if aIv.PhysReg < 0 || aIv.NumRanges == 0 {
			continue
		}
		for j := i + 1; j < a.NumIntervals; j++ {
			bIv := &a.Intervals[j]
			if aIv.PhysReg == bIv.PhysReg && bIv.NumRanges > 0 {
				if _, hit := aIv.NextIntersection(bIv); hit {
					return false
				}
			}
		}
	}
	return true
}
