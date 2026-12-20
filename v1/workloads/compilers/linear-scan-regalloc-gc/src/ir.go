package main

const (
	MaxBlocks   = 80
	MaxInsns    = 480
	MaxVRegs    = 192
	MaxPhysRegs = 16
	BitsetWords = (MaxVRegs + 63) / 64
)

type InsnOp uint8

const (
	OpAlu InsnOp = iota
	OpMul
	OpLoad
	OpStore
	OpCall
	OpBranch
)

type IRInsn struct {
	Op      InsnOp
	Dst     int16 // -1 if none
	Src1    int16 // -1 if none
	Src2    int16 // -1 if none
	Clobber uint16 // bitmask of clobbered physical registers (e.g. caller-saved at calls)
	Pos     int32  // assigned RPO position
}

type BasicBlock struct {
	InsnStart int
	InsnCount int
	Succs     [2]int16
	NumSuccs  int
	Preds     [8]int16
	NumPreds  int
	FromPos   int32
	ToPos     int32
}

type FunctionIR struct {
	Blocks    [MaxBlocks]BasicBlock
	NumBlocks int
	Insns     [MaxInsns]IRInsn
	NumInsns  int
	NumVRegs  int
	RPO       [MaxBlocks]int
	RPOLen    int

	// Preallocated scratch for ComputeRPO (avoids TinyGo heap escape)
	rpoVisited  [MaxBlocks]bool
	rpoPost     [MaxBlocks]int
	rpoStackB   [MaxBlocks]int
	rpoStackIdx [MaxBlocks]int
}

func (f *FunctionIR) Reset() {
	f.NumBlocks = 0
	f.NumInsns = 0
	f.NumVRegs = 0
	f.RPOLen = 0
}

func (f *FunctionIR) AddEdge(from, to int) {
	if from < 0 || from >= f.NumBlocks || to < 0 || to >= f.NumBlocks {
		return
	}
	fb := &f.Blocks[from]
	for i := 0; i < fb.NumSuccs; i++ {
		if int(fb.Succs[i]) == to {
			return
		}
	}
	tb := &f.Blocks[to]
	if fb.NumSuccs < 2 && tb.NumPreds < 8 {
		fb.Succs[fb.NumSuccs] = int16(to)
		fb.NumSuccs++
		tb.Preds[tb.NumPreds] = int16(from)
		tb.NumPreds++
	}
}

func (f *FunctionIR) ComputeRPO() {
	for i := 0; i < f.NumBlocks; i++ {
		f.rpoVisited[i] = false
	}
	sp := 0
	postLen := 0

	if f.NumBlocks == 0 {
		f.RPOLen = 0
		return
	}

	f.rpoVisited[0] = true
	f.rpoStackB[0] = 0
	f.rpoStackIdx[0] = 0
	sp = 1

	for sp > 0 {
		top := sp - 1
		b := f.rpoStackB[top]
		si := f.rpoStackIdx[top]
		if si < f.Blocks[b].NumSuccs {
			f.rpoStackIdx[top]++
			nxt := int(f.Blocks[b].Succs[si])
			if !f.rpoVisited[nxt] {
				f.rpoVisited[nxt] = true
				f.rpoStackB[sp] = nxt
				f.rpoStackIdx[sp] = 0
				sp++
			}
		} else {
			f.rpoPost[postLen] = b
			postLen++
			sp--
		}
	}

	f.RPOLen = postLen
	for i := 0; i < postLen; i++ {
		f.RPO[i] = f.rpoPost[postLen-1-i]
	}

	// Number instructions in RPO order with step=2 so odd positions can represent split/call clobbers cleanly
	pos := int32(2)
	for i := 0; i < f.RPOLen; i++ {
		b := f.RPO[i]
		blk := &f.Blocks[b]
		blk.FromPos = pos
		for k := 0; k < blk.InsnCount; k++ {
			f.Insns[blk.InsnStart+k].Pos = pos
			pos += 2
		}
		blk.ToPos = pos
	}
}

func splitmix64(s *uint64) uint64 {
	*s += 0x9e3779b97f4a7c15
	z := *s
	z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9
	z = (z ^ (z >> 27)) * 0x94d049bb133111eb
	return z ^ (z >> 31)
}

func pickVReg(rng *uint64, initCnt, numVRegs int) int16 {
	v := splitmix64(rng)
	if (v & 3) == 0 {
		return int16(v % uint64(initCnt))
	}
	return int16(v % uint64(numVRegs))
}

func GenerateFunction(f *FunctionIR, numBlocks, numVRegs int, seed uint64) {
	f.Reset()
	if numBlocks > MaxBlocks {
		numBlocks = MaxBlocks
	}
	if numVRegs > MaxVRegs {
		numVRegs = MaxVRegs
	}
	f.NumBlocks = numBlocks
	f.NumVRegs = numVRegs

	rng := seed ^ 0x4c494e5343414e31

	// Entry block initializes a pool of live-through variables to create realistic register pressure
	initCnt := 12
	if initCnt > numVRegs {
		initCnt = numVRegs
	}
	f.Blocks[0].InsnStart = 0
	f.Blocks[0].NumSuccs = 0
	f.Blocks[0].NumPreds = 0
	for v := 0; v < initCnt && f.NumInsns < MaxInsns; v++ {
		f.Insns[f.NumInsns] = IRInsn{
			Op:   OpLoad,
			Dst:  int16(v),
			Src1: -1,
			Src2: -1,
		}
		f.NumInsns++
	}
	f.Blocks[0].InsnCount = f.NumInsns

	for b := 1; b < numBlocks; b++ {
		blk := &f.Blocks[b]
		blk.NumSuccs = 0
		blk.NumPreds = 0
		blk.InsnStart = f.NumInsns

		cnt := 4 + int(splitmix64(&rng)%5)
		if f.NumInsns+cnt > MaxInsns {
			cnt = MaxInsns - f.NumInsns
		}
		blk.InsnCount = cnt

		for k := 0; k < cnt; k++ {
			r := splitmix64(&rng)
			op := OpAlu
			clob := uint16(0)
			if k == cnt-1 && b < numBlocks-1 {
				op = OpBranch
			} else if (r % 13) == 0 {
				op = OpCall
				clob = 0x000F // caller-saved physical regs r0..r3 clobbered
			} else if (r % 5) == 0 {
				op = OpLoad
			} else if (r % 7) == 0 {
				op = OpMul
			}

			var dst int16 = -1
			var src1 int16 = -1
			var src2 int16 = -1

			src1 = pickVReg(&rng, initCnt, numVRegs)
			if op == OpAlu || op == OpMul || op == OpCall {
				src2 = pickVReg(&rng, initCnt, numVRegs)
			}
			if op != OpBranch && op != OpStore {
				dst = pickVReg(&rng, initCnt, numVRegs)
			}
			if op == OpBranch {
				src2 = -1
			}

			f.Insns[f.NumInsns] = IRInsn{
				Op:      op,
				Dst:     dst,
				Src1:    src1,
				Src2:    src2,
				Clobber: clob,
			}
			f.NumInsns++
		}
	}

	// Wire structured diamond + loop CFG
	for b := 0; b < numBlocks-1; b++ {
		r := splitmix64(&rng)
		f.AddEdge(b, b+1)
		if (r&1) == 0 && b+2 < numBlocks {
			f.AddEdge(b, b+2)
		}
		if b > 3 && (b%6 == 0) {
			hdr := b - 2 - int((r>>4)%2)
			if hdr >= 1 {
				f.AddEdge(b, hdr)
			}
		}
	}

	f.ComputeRPO()
}
