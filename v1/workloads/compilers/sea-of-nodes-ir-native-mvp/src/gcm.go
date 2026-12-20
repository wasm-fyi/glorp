package main

const MaxBlocks = 32

type SchedBlock struct {
	CtrlID    int32
	DomDepth  int32
	LoopDepth int32
	IDom      int32
	Succs     [2]int32
	NumSuccs  int
	Preds     [8]int32
	NumPreds  int
	Instrs    [64]int32
	NumInstrs int
	TermID    int32
}

type ScheduledCFG struct {
	Blocks      [MaxBlocks]SchedBlock
	NumBlocks   int
	CtrlToBlock [MaxNodes]int32
	NodeBlock   [MaxNodes]int32
	HoistedOps  uint32
	SunkOps     uint32
}

type GcmScratch struct {
	CtrlSuccs    [MaxNodes][8]int32
	NumCtrlSuccs [MaxNodes]uint8
	Visited      [MaxNodes]bool
	Post         [MaxBlocks]int32
	PostLen      int
	InLoop       [MaxBlocks]bool
	EarlyBlk     [MaxNodes]int32
	EarlyVis     [MaxNodes]bool
	LateVis      [MaxNodes]bool
	TopoDepth    [MaxNodes]int32
	TopoVis      [MaxNodes]bool
}

var (
	gCfgA ScheduledCFG
	gCfgB ScheduledCFG
	gGcm  GcmScratch
)

func gcmAddCtrlEdge(from, to int32) {
	if from < 0 || to < 0 {
		return
	}
	cnt := gGcm.NumCtrlSuccs[from]
	for k := uint8(0); k < cnt; k++ {
		if gGcm.CtrlSuccs[from][k] == to {
			return
		}
	}
	if cnt < 8 {
		gGcm.CtrlSuccs[from][cnt] = to
		gGcm.NumCtrlSuccs[from]++
	}
}

func gcmDfsCtrl(g *Graph, id int32) {
	if id < 0 || gGcm.Visited[id] || g.Nodes[id].Kind == NDead {
		return
	}
	gGcm.Visited[id] = true
	cnt := gGcm.NumCtrlSuccs[id]
	for k := uint8(0); k < cnt; k++ {
		gcmDfsCtrl(g, gGcm.CtrlSuccs[id][k])
	}
	if gGcm.PostLen < MaxBlocks {
		gGcm.Post[gGcm.PostLen] = id
		gGcm.PostLen++
	}
}

func gcmIntersect(cfg *ScheduledCFG, b1, b2 int32) int32 {
	f1, f2 := b1, b2
	for f1 != f2 {
		for f1 > f2 {
			f1 = cfg.Blocks[f1].IDom
		}
		for f2 > f1 {
			f2 = cfg.Blocks[f2].IDom
		}
	}
	return f1
}

func gcmLca(cfg *ScheduledCFG, a, b int32) int32 {
	if a < 0 {
		return b
	}
	if b < 0 {
		return a
	}
	for cfg.Blocks[a].DomDepth > cfg.Blocks[b].DomDepth {
		a = cfg.Blocks[a].IDom
	}
	for cfg.Blocks[b].DomDepth > cfg.Blocks[a].DomDepth {
		b = cfg.Blocks[b].IDom
	}
	for a != b {
		a = cfg.Blocks[a].IDom
		b = cfg.Blocks[b].IDom
	}
	return a
}

func gcmSchedEarly(g *Graph, cfg *ScheduledCFG, id int32) int32 {
	if id < 0 || g.Nodes[id].Kind == NDead {
		return 0
	}
	if cfg.NodeBlock[id] >= 0 {
		return cfg.NodeBlock[id]
	}
	if gGcm.EarlyVis[id] {
		return gGcm.EarlyBlk[id]
	}
	gGcm.EarlyVis[id] = true
	var best int32 = 0
	if g.Nodes[id].NumInputs > 0 && g.Nodes[id].Inputs[0] >= 0 {
		if b := cfg.CtrlToBlock[g.Nodes[id].Inputs[0]]; b >= 0 {
			best = b
		}
	}
	startSlot := uint8(1)
	if g.Nodes[id].Kind == NProj {
		startSlot = 0
	}
	for s := startSlot; s < g.Nodes[id].NumInputs; s++ {
		bIn := gcmSchedEarly(g, cfg, g.Nodes[id].Inputs[s])
		if cfg.Blocks[bIn].DomDepth > cfg.Blocks[best].DomDepth {
			best = bIn
		}
	}
	gGcm.EarlyBlk[id] = best
	return best
}

func gcmSchedLate(g *Graph, cfg *ScheduledCFG, id int32) int32 {
	if id < 0 || g.Nodes[id].Kind == NDead {
		return 0
	}
	if cfg.NodeBlock[id] >= 0 {
		return cfg.NodeBlock[id]
	}
	if gGcm.LateVis[id] {
		return cfg.NodeBlock[id]
	}
	gGcm.LateVis[id] = true

	var late int32 = -1
	n := &g.Nodes[id]
	for ui := uint8(0); ui < n.NumUsers; ui++ {
		u := n.Users[ui]
		if g.Nodes[u].Kind == NDead {
			continue
		}
		if g.Nodes[u].Kind == NPhi {
			reg := g.Nodes[u].Inputs[0]
			for s := uint8(1); s < g.Nodes[u].NumInputs; s++ {
				if g.Nodes[u].Inputs[s] == id {
					predCtrl := g.Nodes[reg].Inputs[s-1]
					if pb := cfg.CtrlToBlock[predCtrl]; pb >= 0 {
						late = gcmLca(cfg, late, pb)
					}
				}
			}
		} else {
			ub := gcmSchedLate(g, cfg, u)
			late = gcmLca(cfg, late, ub)
		}
	}

	early := gGcm.EarlyBlk[id]
	if early < 0 {
		early = 0
	}
	if late < 0 {
		late = early
	}
	best := late
	cur := late
	for {
		if cfg.Blocks[cur].LoopDepth < cfg.Blocks[best].LoopDepth {
			best = cur
		}
		if cur == early || cur == 0 || cfg.Blocks[cur].IDom < 0 {
			break
		}
		cur = cfg.Blocks[cur].IDom
	}
	if best != early && cfg.Blocks[best].LoopDepth < cfg.Blocks[late].LoopDepth {
		cfg.HoistedOps++
	} else if best == late && cfg.Blocks[best].DomDepth > cfg.Blocks[early].DomDepth {
		cfg.SunkOps++
	}
	cfg.NodeBlock[id] = best
	return best
}

func gcmCalcTopoDepth(g *Graph, cfg *ScheduledCFG, b int32, id int32) int32 {
	if gGcm.TopoVis[id] {
		return gGcm.TopoDepth[id]
	}
	gGcm.TopoVis[id] = true
	var d int32 = 0
	startSlot := uint8(1)
	if g.Nodes[id].Kind == NProj {
		startSlot = 0
	}
	for s := startSlot; s < g.Nodes[id].NumInputs; s++ {
		inID := g.Nodes[id].Inputs[s]
		if inID >= 0 && cfg.NodeBlock[inID] == b && g.Nodes[inID].Kind != NPhi {
			sub := gcmCalcTopoDepth(g, cfg, b, inID) + 1
			if sub > d {
				d = sub
			}
		}
	}
	gGcm.TopoDepth[id] = d
	return d
}

func ScheduleGCM(g *Graph, cfg *ScheduledCFG) {
	cfg.NumBlocks = 0
	cfg.HoistedOps = 0
	cfg.SunkOps = 0
	for i := 0; i < MaxNodes; i++ {
		cfg.CtrlToBlock[i] = -1
		cfg.NodeBlock[i] = -1
		gGcm.NumCtrlSuccs[i] = 0
		gGcm.Visited[i] = false
		gGcm.EarlyBlk[i] = -1
		gGcm.EarlyVis[i] = false
		gGcm.LateVis[i] = false
		gGcm.TopoDepth[i] = 0
		gGcm.TopoVis[i] = false
	}

	for i := int32(0); i < g.NumNodes; i++ {
		if g.Nodes[i].Kind == NDead || !g.IsControl(i) {
			continue
		}
		for ui := uint8(0); ui < g.Nodes[i].NumUsers; ui++ {
			u := g.Nodes[i].Users[ui]
			if g.Nodes[u].Kind != NDead && g.IsControl(u) {
				gcmAddCtrlEdge(i, u)
			}
		}
		if g.Nodes[i].Kind == NRegion || g.Nodes[i].Kind == NLoop {
			for ii := uint8(0); ii < g.Nodes[i].NumInputs; ii++ {
				p := g.Nodes[i].Inputs[ii]
				if p >= 0 && g.IsControl(p) {
					gcmAddCtrlEdge(p, i)
				}
			}
		}
	}

	gGcm.PostLen = 0
	gcmDfsCtrl(g, g.StartID)

	for k := gGcm.PostLen - 1; k >= 0; k-- {
		cid := gGcm.Post[k]
		if g.IsCFGBlock(cid) && cfg.NumBlocks < MaxBlocks {
			bIdx := cfg.NumBlocks
			cfg.NumBlocks++
			cfg.CtrlToBlock[cid] = int32(bIdx)
			cfg.NodeBlock[cid] = int32(bIdx)
			cfg.Blocks[bIdx] = SchedBlock{
				CtrlID: cid,
				TermID: -1,
				IDom:   -1,
			}
		}
	}

	for bIdx := 0; bIdx < cfg.NumBlocks; bIdx++ {
		cid := cfg.Blocks[bIdx].CtrlID
		cnt := gGcm.NumCtrlSuccs[cid]
		for k := uint8(0); k < cnt; k++ {
			s := gGcm.CtrlSuccs[cid][k]
			if g.Nodes[s].Kind == NIf {
				cfg.Blocks[bIdx].TermID = s
				cfg.NodeBlock[s] = int32(bIdx)
				var tBlk, fBlk int32 = -1, -1
				sc := gGcm.NumCtrlSuccs[s]
				for p := uint8(0); p < sc; p++ {
					proj := gGcm.CtrlSuccs[s][p]
					if g.Nodes[proj].Kind == NIfTrue {
						tBlk = cfg.CtrlToBlock[proj]
					} else if g.Nodes[proj].Kind == NIfFalse {
						fBlk = cfg.CtrlToBlock[proj]
					}
				}
				if tBlk >= 0 && fBlk >= 0 {
					cfg.Blocks[bIdx].Succs[0] = tBlk
					cfg.Blocks[bIdx].Succs[1] = fBlk
					cfg.Blocks[bIdx].NumSuccs = 2
					if cfg.Blocks[tBlk].NumPreds < 8 {
						cfg.Blocks[tBlk].Preds[cfg.Blocks[tBlk].NumPreds] = int32(bIdx)
						cfg.Blocks[tBlk].NumPreds++
					}
					if cfg.Blocks[fBlk].NumPreds < 8 {
						cfg.Blocks[fBlk].Preds[cfg.Blocks[fBlk].NumPreds] = int32(bIdx)
						cfg.Blocks[fBlk].NumPreds++
					}
				}
			} else if g.Nodes[s].Kind == NReturn {
				cfg.Blocks[bIdx].TermID = s
				cfg.NodeBlock[s] = int32(bIdx)
			} else if sb := cfg.CtrlToBlock[s]; sb >= 0 {
				if cfg.Blocks[bIdx].NumSuccs < 2 {
					cfg.Blocks[bIdx].Succs[cfg.Blocks[bIdx].NumSuccs] = sb
					cfg.Blocks[bIdx].NumSuccs++
					if cfg.Blocks[sb].NumPreds < 8 {
						cfg.Blocks[sb].Preds[cfg.Blocks[sb].NumPreds] = int32(bIdx)
						cfg.Blocks[sb].NumPreds++
					}
				}
			}
		}
	}

	nB := cfg.NumBlocks
	if nB == 0 {
		return
	}
	cfg.Blocks[0].IDom = 0

	changed := true
	for changed {
		changed = false
		for b := 1; b < nB; b++ {
			newIDom := int32(-1)
			for pi := 0; pi < cfg.Blocks[b].NumPreds; pi++ {
				p := cfg.Blocks[b].Preds[pi]
				if cfg.Blocks[p].IDom >= 0 {
					if newIDom < 0 {
						newIDom = p
					} else {
						newIDom = gcmIntersect(cfg, p, newIDom)
					}
				}
			}
			if newIDom >= 0 && cfg.Blocks[b].IDom != newIDom {
				cfg.Blocks[b].IDom = newIDom
				changed = true
			}
		}
	}

	cfg.Blocks[0].DomDepth = 0
	for b := 1; b < nB; b++ {
		if cfg.Blocks[b].IDom >= 0 {
			cfg.Blocks[b].DomDepth = cfg.Blocks[cfg.Blocks[b].IDom].DomDepth + 1
		}
	}

	for b := 0; b < nB; b++ {
		if g.Nodes[cfg.Blocks[b].CtrlID].Kind == NLoop && cfg.Blocks[b].NumPreds >= 2 {
			hdr := int32(b)
			back := cfg.Blocks[b].Preds[1]
			for i := 0; i < nB; i++ {
				gGcm.InLoop[i] = false
			}
			gGcm.InLoop[hdr] = true
			var stack [MaxBlocks]int32
			sp := 0
			gGcm.InLoop[back] = true
			stack[sp] = back
			sp++
			for sp > 0 {
				sp--
				cur := stack[sp]
				for pi := 0; pi < cfg.Blocks[cur].NumPreds; pi++ {
					p := cfg.Blocks[cur].Preds[pi]
					if !gGcm.InLoop[p] {
						gGcm.InLoop[p] = true
						stack[sp] = p
						sp++
					}
				}
			}
			for i := 0; i < nB; i++ {
				if gGcm.InLoop[i] {
					cfg.Blocks[i].LoopDepth++
				}
			}
		}
	}

	for i := int32(0); i < g.NumNodes; i++ {
		n := &g.Nodes[i]
		if n.Kind == NDead || g.IsControl(i) {
			continue
		}
		if n.Kind == NConst || n.Kind == NParam {
			cfg.NodeBlock[i] = 0
		} else if n.Kind == NPhi && n.NumInputs > 0 {
			if b := cfg.CtrlToBlock[n.Inputs[0]]; b >= 0 {
				cfg.NodeBlock[i] = b
			}
		}
	}

	for i := int32(0); i < g.NumNodes; i++ {
		if g.Nodes[i].Kind != NDead && !g.IsControl(i) && cfg.NodeBlock[i] < 0 {
			_ = gcmSchedEarly(g, cfg, i)
		}
	}

	for i := int32(0); i < g.NumNodes; i++ {
		if g.Nodes[i].Kind != NDead && !g.IsControl(i) && cfg.NodeBlock[i] < 0 {
			_ = gcmSchedLate(g, cfg, i)
		}
	}

	for i := int32(0); i < g.NumNodes; i++ {
		n := &g.Nodes[i]
		if n.Kind == NDead || g.IsControl(i) || n.Kind == NPhi || n.Kind == NConst || n.Kind == NParam {
			continue
		}
		b := cfg.NodeBlock[i]
		if b >= 0 && int(b) < nB && cfg.Blocks[b].NumInstrs < 64 {
			cfg.Blocks[b].Instrs[cfg.Blocks[b].NumInstrs] = i
			cfg.Blocks[b].NumInstrs++
		}
	}

	for b := 0; b < nB; b++ {
		cnt := cfg.Blocks[b].NumInstrs
		if cnt <= 1 {
			continue
		}
		for i := 0; i < cnt; i++ {
			_ = gcmCalcTopoDepth(g, cfg, int32(b), cfg.Blocks[b].Instrs[i])
		}
		for i := 1; i < cnt; i++ {
			key := cfg.Blocks[b].Instrs[i]
			dk := gGcm.TopoDepth[key]
			j := i - 1
			for j >= 0 {
				dj := gGcm.TopoDepth[cfg.Blocks[b].Instrs[j]]
				if dj < dk || (dj == dk && cfg.Blocks[b].Instrs[j] < key) {
					break
				}
				cfg.Blocks[b].Instrs[j+1] = cfg.Blocks[b].Instrs[j]
				j--
			}
			cfg.Blocks[b].Instrs[j+1] = key
		}
	}
}
