package main

import "sort"

type WorkItem struct {
	OpID    int16
	Benefit int32
}

type LoweringStats struct {
	PatternsApplied int32
	InitialOps      int32
	FinalOps        int32
	ScfLoops        int32
	ArithOps        int32
	MemrefOps       int32
}

type Worklist []WorkItem

func (w Worklist) Len() int           { return len(w) }
func (w Worklist) Swap(i, j int)      { w[i], w[j] = w[j], w[i] }
func (w Worklist) Less(i, j int) bool {
	if w[i].Benefit != w[j].Benefit {
		return w[i].Benefit > w[j].Benefit
	}
	return w[i].OpID < w[j].OpID
}

var gWorkItems [MaxOps]WorkItem

// ApplyGreedyDialectLowering drives progressive dialect lowering until all illegal linalg ops
// are converted to legal scf + memref + arith scalar loop IR.
func ApplyGreedyDialectLowering(m *Module) LoweringStats {
	var stats LoweringStats
	stats.InitialOps = int32(m.NumOps)

	for pass := 0; pass < 8; pass++ {
		n := 0
		for id := int16(0); id < m.NumOps; id++ {
			if !m.Ops[id].Alive {
				continue
			}
			for p := 0; p < len(gConversionPatterns); p++ {
				if m.Ops[id].Kind == gConversionPatterns[p].TargetKind {
					gWorkItems[n] = WorkItem{OpID: id, Benefit: gConversionPatterns[p].Benefit}
					n++
					break
				}
			}
		}
		if n == 0 {
			break
		}
		sort.Sort(Worklist(gWorkItems[:n]))

		appliedThisPass := false
		for i := 0; i < n; i++ {
			opID := gWorkItems[i].OpID
			if !m.Ops[opID].Alive {
				continue
			}
			for p := 0; p < len(gConversionPatterns); p++ {
				if m.Ops[opID].Kind == gConversionPatterns[p].TargetKind {
					if gConversionPatterns[p].Apply(m, opID) {
						stats.PatternsApplied++
						appliedThisPass = true
					}
					break
				}
			}
		}
		if !appliedThisPass {
			break
		}
	}

	_, scfCnt, memCnt, arithCnt := m.CountDialectOps()
	stats.FinalOps = scfCnt + memCnt + arithCnt
	stats.ScfLoops = scfCnt
	stats.MemrefOps = memCnt
	stats.ArithOps = arithCnt
	return stats
}
