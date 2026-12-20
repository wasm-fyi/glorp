package main

const (
	MaxIntervals  = 4096
	MaxRanges     = 32
	MaxUses       = 48
	MaxSpillSlots = 512
)

type Bitset [BitsetWords]uint64

func (b *Bitset) Zero() {
	for i := 0; i < BitsetWords; i++ {
		b[i] = 0
	}
}

func (b *Bitset) Set(v int) {
	if v >= 0 && v < MaxVRegs {
		b[v>>6] |= uint64(1) << uint(v&63)
	}
}

func (b *Bitset) Clear(v int) {
	if v >= 0 && v < MaxVRegs {
		b[v>>6] &^= uint64(1) << uint(v&63)
	}
}

func (b *Bitset) Test(v int) bool {
	if v < 0 || v >= MaxVRegs {
		return false
	}
	return (b[v>>6] & (uint64(1) << uint(v&63))) != 0
}

type LiveRange struct {
	From int32
	To   int32
}

type UseKind uint8

const (
	UseDef UseKind = iota
	UseAnyReg
	UseMustReg
)

type UsePos struct {
	Pos  int32
	Kind UseKind
}

// Interval represents a live virtual register (or split child) with sorted disjoint ranges.
type Interval struct {
	ID        int32
	VReg      int32
	ParentID  int32
	PhysReg   int32 // -1 if unassigned or spilled
	SpillSlot int32 // -1 if in register
	IsFixed   bool
	NumRanges int
	Ranges    [MaxRanges]LiveRange
	NumUses   int
	Uses      [MaxUses]UsePos
}

func (iv *Interval) Reset(id, vreg int32, isFixed bool, physReg int32) {
	iv.ID = id
	iv.VReg = vreg
	iv.ParentID = -1
	iv.PhysReg = physReg
	iv.SpillSlot = -1
	iv.IsFixed = isFixed
	iv.NumRanges = 0
	iv.NumUses = 0
}

func (iv *Interval) Start() int32 {
	if iv.NumRanges == 0 {
		return 0
	}
	return iv.Ranges[0].From
}

func (iv *Interval) End() int32 {
	if iv.NumRanges == 0 {
		return 0
	}
	return iv.Ranges[iv.NumRanges-1].To
}

func (iv *Interval) AddRange(from, to int32) {
	if from >= to {
		return
	}
	n := iv.NumRanges
	if n == 0 {
		iv.Ranges[0] = LiveRange{From: from, To: to}
		iv.NumRanges = 1
		return
	}
	// Fast path: prepend/merge at index 0 during backward walk
	if to < iv.Ranges[0].From {
		if n < MaxRanges {
			for i := n; i > 0; i-- {
				iv.Ranges[i] = iv.Ranges[i-1]
			}
			iv.Ranges[0] = LiveRange{From: from, To: to}
			iv.NumRanges = n + 1
		}
		return
	}
	if to >= iv.Ranges[0].From && from <= iv.Ranges[0].To {
		if from < iv.Ranges[0].From {
			iv.Ranges[0].From = from
		}
		if to > iv.Ranges[0].To {
			iv.Ranges[0].To = to
		}
		for iv.NumRanges > 1 && iv.Ranges[0].To >= iv.Ranges[1].From {
			if iv.Ranges[1].To > iv.Ranges[0].To {
				iv.Ranges[0].To = iv.Ranges[1].To
			}
			for k := 1; k+1 < iv.NumRanges; k++ {
				iv.Ranges[k] = iv.Ranges[k+1]
			}
			iv.NumRanges--
		}
		return
	}
	// General sorted insert & merge
	if n >= MaxRanges {
		// Merge into last range if at capacity
		if from < iv.Ranges[n-1].From {
			iv.Ranges[n-1].From = from
		}
		if to > iv.Ranges[n-1].To {
			iv.Ranges[n-1].To = to
		}
		return
	}
	iv.Ranges[n] = LiveRange{From: from, To: to}
	iv.NumRanges = n + 1
	for i := n; i > 0 && iv.Ranges[i].From < iv.Ranges[i-1].From; i-- {
		iv.Ranges[i], iv.Ranges[i-1] = iv.Ranges[i-1], iv.Ranges[i]
	}
	w := 0
	for i := 1; i < iv.NumRanges; i++ {
		if iv.Ranges[w].To >= iv.Ranges[i].From {
			if iv.Ranges[i].To > iv.Ranges[w].To {
				iv.Ranges[w].To = iv.Ranges[i].To
			}
		} else {
			w++
			iv.Ranges[w] = iv.Ranges[i]
		}
	}
	iv.NumRanges = w + 1
}

func (iv *Interval) SetFrom(newFrom int32) {
	if iv.NumRanges == 0 {
		return
	}
	if newFrom < iv.Ranges[0].To {
		iv.Ranges[0].From = newFrom
		return
	}
	idx := 0
	for idx < iv.NumRanges && iv.Ranges[idx].To <= newFrom {
		idx++
	}
	if idx < iv.NumRanges {
		if newFrom > iv.Ranges[idx].From {
			iv.Ranges[idx].From = newFrom
		}
		rem := iv.NumRanges - idx
		for k := 0; k < rem; k++ {
			iv.Ranges[k] = iv.Ranges[idx+k]
		}
		iv.NumRanges = rem
	} else {
		iv.NumRanges = 0
	}
}

func (iv *Interval) AddUse(pos int32, kind UseKind) {
	if iv.NumUses >= MaxUses {
		return
	}
	n := iv.NumUses
	iv.Uses[n] = UsePos{Pos: pos, Kind: kind}
	iv.NumUses = n + 1
	for i := n; i > 0 && iv.Uses[i].Pos < iv.Uses[i-1].Pos; i-- {
		iv.Uses[i], iv.Uses[i-1] = iv.Uses[i-1], iv.Uses[i]
	}
}

func (iv *Interval) Covers(pos int32) bool {
	for i := 0; i < iv.NumRanges; i++ {
		r := iv.Ranges[i]
		if pos < r.From {
			return false
		}
		if pos < r.To {
			return true
		}
	}
	return false
}

func (iv *Interval) NextIntersection(other *Interval) (int32, bool) {
	i, j := 0, 0
	for i < iv.NumRanges && j < other.NumRanges {
		a := iv.Ranges[i]
		b := other.Ranges[j]
		if a.To <= b.From {
			i++
		} else if b.To <= a.From {
			j++
		} else {
			start := a.From
			if b.From > start {
				start = b.From
			}
			return start, true
		}
	}
	return 0, false
}

func (iv *Interval) FindHoleInRange(minPos, maxPos int32) (int32, bool) {
	for i := 0; i+1 < iv.NumRanges; i++ {
		holeStart := iv.Ranges[i].To
		if holeStart > minPos && holeStart <= maxPos {
			return holeStart, true
		}
	}
	return 0, false
}

func (iv *Interval) NextUseAfter(pos int32, mustRegOnly bool) (int32, bool) {
	for i := 0; i < iv.NumUses; i++ {
		u := iv.Uses[i]
		if u.Pos >= pos {
			if !mustRegOnly || u.Kind == UseMustReg {
				return u.Pos, true
			}
		}
	}
	return 0, false
}

type LivenessCtx struct {
	LiveUse   [MaxBlocks]Bitset
	LiveDef   [MaxBlocks]Bitset
	LiveIn    [MaxBlocks]Bitset
	LiveOut   [MaxBlocks]Bitset
	VRegToIdx [MaxVRegs]int
}

func ensureInterval(v int, vregToIdx *[MaxVRegs]int, intervals *[MaxIntervals]Interval, numIntervals *int) *Interval {
	idx := vregToIdx[v]
	if idx < 0 {
		idx = *numIntervals
		if idx >= MaxIntervals {
			return &intervals[MaxIntervals-1]
		}
		*numIntervals = idx + 1
		vregToIdx[v] = idx
		intervals[idx].Reset(int32(idx), int32(v), false, -1)
	}
	return &intervals[idx]
}

func BuildIntervals(f *FunctionIR, lctx *LivenessCtx, intervals *[MaxIntervals]Interval, numIntervals *int, fixed *[MaxPhysRegs]Interval) {
	for i := 0; i < f.RPOLen; i++ {
		b := f.RPO[i]
		lctx.LiveUse[b].Zero()
		lctx.LiveDef[b].Zero()
		lctx.LiveIn[b].Zero()
		lctx.LiveOut[b].Zero()

		blk := &f.Blocks[b]
		for k := 0; k < blk.InsnCount; k++ {
			ins := &f.Insns[blk.InsnStart+k]
			if ins.Src1 >= 0 && !lctx.LiveDef[b].Test(int(ins.Src1)) {
				lctx.LiveUse[b].Set(int(ins.Src1))
			}
			if ins.Src2 >= 0 && !lctx.LiveDef[b].Test(int(ins.Src2)) {
				lctx.LiveUse[b].Set(int(ins.Src2))
			}
			if ins.Dst >= 0 {
				lctx.LiveDef[b].Set(int(ins.Dst))
			}
		}
	}

	changed := true
	for changed {
		changed = false
		for i := f.RPOLen - 1; i >= 0; i-- {
			b := f.RPO[i]
			blk := &f.Blocks[b]

			var newOut Bitset
			for s := 0; s < blk.NumSuccs; s++ {
				succ := int(blk.Succs[s])
				for w := 0; w < BitsetWords; w++ {
					newOut[w] |= lctx.LiveIn[succ][w]
				}
			}
			lctx.LiveOut[b] = newOut

			for w := 0; w < BitsetWords; w++ {
				nv := lctx.LiveUse[b][w] | (newOut[w] &^ lctx.LiveDef[b][w])
				if nv != lctx.LiveIn[b][w] {
					lctx.LiveIn[b][w] = nv
					changed = true
				}
			}
		}
	}

	*numIntervals = 0
	for v := 0; v < f.NumVRegs; v++ {
		lctx.VRegToIdx[v] = -1
	}

	for r := 0; r < MaxPhysRegs; r++ {
		fixed[r].Reset(int32(-1-r), -1, true, int32(r))
	}

	for i := f.RPOLen - 1; i >= 0; i-- {
		b := f.RPO[i]
		blk := &f.Blocks[b]

		for w := 0; w < BitsetWords; w++ {
			bits := lctx.LiveOut[b][w]
			for bits != 0 {
				tz := trailingZeros64(bits)
				bits &= bits - 1
				v := (w << 6) + tz
				if v < f.NumVRegs {
					ensureInterval(v, &lctx.VRegToIdx, intervals, numIntervals).AddRange(blk.FromPos, blk.ToPos)
				}
			}
		}

		for k := blk.InsnCount - 1; k >= 0; k-- {
			ins := &f.Insns[blk.InsnStart+k]
			if ins.Clobber != 0 {
				for r := 0; r < MaxPhysRegs; r++ {
					if (ins.Clobber & (uint16(1) << uint(r))) != 0 {
						fixed[r].AddRange(ins.Pos, ins.Pos+1)
					}
				}
			}

			if ins.Dst >= 0 {
				iv := ensureInterval(int(ins.Dst), &lctx.VRegToIdx, intervals, numIntervals)
				iv.SetFrom(ins.Pos)
				iv.AddRange(ins.Pos, ins.Pos+1)
				iv.AddUse(ins.Pos, UseDef)
			}
			if ins.Src1 >= 0 {
				iv := ensureInterval(int(ins.Src1), &lctx.VRegToIdx, intervals, numIntervals)
				iv.AddRange(blk.FromPos, ins.Pos+1)
				iv.AddUse(ins.Pos, UseMustReg)
			}
			if ins.Src2 >= 0 {
				iv := ensureInterval(int(ins.Src2), &lctx.VRegToIdx, intervals, numIntervals)
				iv.AddRange(blk.FromPos, ins.Pos+1)
				iv.AddUse(ins.Pos, UseMustReg)
			}
		}
	}
}

func trailingZeros64(x uint64) int {
	if x == 0 {
		return 64
	}
	n := 0
	if (x & 0xFFFFFFFF) == 0 {
		n += 32
		x >>= 32
	}
	if (x & 0xFFFF) == 0 {
		n += 16
		x >>= 16
	}
	if (x & 0xFF) == 0 {
		n += 8
		x >>= 8
	}
	if (x & 0xF) == 0 {
		n += 4
		x >>= 4
	}
	if (x & 0x3) == 0 {
		n += 2
		x >>= 2
	}
	if (x & 0x1) == 0 {
		n++
	}
	return n
}
