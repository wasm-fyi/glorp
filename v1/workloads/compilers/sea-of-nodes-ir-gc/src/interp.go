package main

var (
	gEvalVals [MaxNodes]int64
	gEvalRem  [MaxNodes]int64
)

// Execute a GCM-scheduled Sea-of-Nodes CFG with given input parameters.
func EvalScheduled(g *Graph, cfg *ScheduledCFG, params [3]int64) (int64, bool) {
	for i := int32(0); i < g.NumNodes; i++ {
		gEvalVals[i] = 0
		gEvalRem[i] = 0
		n := &g.Nodes[i]
		if n.Kind == NConst {
			gEvalVals[i] = n.ConstVal
		} else if n.Kind == NParam {
			gEvalVals[i] = params[n.ConstVal]
		}
	}

	curBlk := 0
	prevBlk := -1
	steps := 0

	for steps < 4096 && curBlk >= 0 && curBlk < cfg.NumBlocks {
		steps++
		blk := &cfg.Blocks[curBlk]

		// Determine which predecessor slot of Region/Loop we entered from
		predSlot := uint8(0)
		if prevBlk >= 0 && (g.Nodes[blk.CtrlID].Kind == NRegion || g.Nodes[blk.CtrlID].Kind == NLoop) {
			prevCtrl := cfg.Blocks[prevBlk].CtrlID
			rn := &g.Nodes[blk.CtrlID]
			for s := uint8(0); s < rn.NumInputs; s++ {
				if rn.Inputs[s] == prevCtrl {
					predSlot = s
					break
				}
			}
		}

		// Evaluate all Phis pinned to this block simultaneously
		ctrlNode := &g.Nodes[blk.CtrlID]
		if ctrlNode.Kind == NRegion || ctrlNode.Kind == NLoop {
			var phiIds [16]int32
			var phiVals [16]int64
			cnt := 0
			for ui := uint8(0); ui < ctrlNode.NumUsers; ui++ {
				u := ctrlNode.Users[ui]
				if g.Nodes[u].Kind == NPhi && cnt < 16 {
					phiIds[cnt] = u
					phiVals[cnt] = gEvalVals[g.Nodes[u].Inputs[predSlot+1]]
					cnt++
				}
			}
			for k := 0; k < cnt; k++ {
				gEvalVals[phiIds[k]] = phiVals[k]
			}
		}

		// Execute scheduled instructions in topological order
		for ii := 0; ii < blk.NumInstrs; ii++ {
			id := blk.Instrs[ii]
			n := &g.Nodes[id]
			switch n.Kind {
			case NDivMod:
				a := gEvalVals[n.Inputs[1]]
				b := gEvalVals[n.Inputs[2]]
				if b != 0 {
					gEvalVals[id] = a / b
					gEvalRem[id] = a % b
				}
			case NProj:
				dm := n.Inputs[0]
				if n.ProjIdx == 0 {
					gEvalVals[id] = gEvalVals[dm]
				} else {
					gEvalVals[id] = gEvalRem[dm]
				}
			case NAdd:
				gEvalVals[id] = gEvalVals[n.Inputs[1]] + gEvalVals[n.Inputs[2]]
			case NSub:
				gEvalVals[id] = gEvalVals[n.Inputs[1]] - gEvalVals[n.Inputs[2]]
			case NMul:
				gEvalVals[id] = gEvalVals[n.Inputs[1]] * gEvalVals[n.Inputs[2]]
			case NDiv:
				d := gEvalVals[n.Inputs[2]]
				if d != 0 {
					gEvalVals[id] = gEvalVals[n.Inputs[1]] / d
				}
			case NAnd:
				gEvalVals[id] = gEvalVals[n.Inputs[1]] & gEvalVals[n.Inputs[2]]
			case NOr:
				gEvalVals[id] = gEvalVals[n.Inputs[1]] | gEvalVals[n.Inputs[2]]
			case NXor:
				gEvalVals[id] = gEvalVals[n.Inputs[1]] ^ gEvalVals[n.Inputs[2]]
			case NShl:
				gEvalVals[id] = gEvalVals[n.Inputs[1]] << uint(gEvalVals[n.Inputs[2]]&63)
			case NShr:
				gEvalVals[id] = int64(uint64(gEvalVals[n.Inputs[1]]) >> uint(gEvalVals[n.Inputs[2]]&63))
			case NCmpLT:
				if gEvalVals[n.Inputs[1]] < gEvalVals[n.Inputs[2]] {
					gEvalVals[id] = 1
				} else {
					gEvalVals[id] = 0
				}
			case NCmpEQ:
				if gEvalVals[n.Inputs[1]] == gEvalVals[n.Inputs[2]] {
					gEvalVals[id] = 1
				} else {
					gEvalVals[id] = 0
				}
			}
		}

		// Terminator
		if blk.TermID >= 0 {
			term := &g.Nodes[blk.TermID]
			if term.Kind == NReturn {
				return gEvalVals[term.Inputs[1]], true
			}
			if term.Kind == NIf {
				cond := gEvalVals[term.Inputs[1]]
				prevBlk = curBlk
				if cond != 0 {
					curBlk = int(blk.Succs[0])
				} else {
					curBlk = int(blk.Succs[1])
				}
				continue
			}
		}

		if blk.NumSuccs > 0 {
			prevBlk = curBlk
			curBlk = int(blk.Succs[0])
		} else {
			break
		}
	}
	return 0, false
}
