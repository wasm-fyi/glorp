package main

type OptStats struct {
	ConstantFolds      uint32
	AlgebraicIdent     uint32
	GvnHits            uint32
	DeadBranchesPruned uint32
}

type GvnKey struct {
	Kind    NodeKind
	ProjIdx uint8
	Const   int64
	In0     int32
	In1     int32
	In2     int32
}

type GvnEntry struct {
	Used   bool
	Key    GvnKey
	NodeID int32
}

const GvnCap = 512

type OptCtx struct {
	Work   [MaxNodes * 2]int32
	InWork [MaxNodes]bool
	Gvn    [GvnCap]GvnEntry
}

var gOpt OptCtx

func isCommutative(k NodeKind) bool {
	switch k {
	case NAdd, NMul, NAnd, NOr, NXor, NCmpEQ:
		return true
	}
	return false
}

func isPowerOfTwo(v int64) (int64, bool) {
	if v > 0 && (v&(v-1)) == 0 {
		var shift int64
		for (int64(1) << uint(shift)) < v {
			shift++
		}
		return shift, true
	}
	return 0, false
}

func evalBinConst(k NodeKind, a, b int64) (int64, bool) {
	switch k {
	case NAdd:
		return a + b, true
	case NSub:
		return a - b, true
	case NMul:
		return a * b, true
	case NDiv:
		if b != 0 {
			return a / b, true
		}
	case NAnd:
		return a & b, true
	case NOr:
		return a | b, true
	case NXor:
		return a ^ b, true
	case NShl:
		return a << uint(b&63), true
	case NShr:
		return int64(uint64(a) >> uint(b&63)), true
	case NCmpLT:
		if a < b {
			return 1, true
		}
		return 0, true
	case NCmpEQ:
		if a == b {
			return 1, true
		}
		return 0, true
	}
	return 0, false
}

func makeGvnKey(n *Node) (GvnKey, bool) {
	switch n.Kind {
	case NConst:
		return GvnKey{Kind: NConst, Const: n.ConstVal}, true
	case NParam:
		return GvnKey{Kind: NParam, Const: n.ConstVal}, true
	case NProj:
		if n.NumInputs == 1 && n.Inputs[0] >= 0 {
			return GvnKey{Kind: NProj, ProjIdx: n.ProjIdx, In0: n.Inputs[0]}, true
		}
	case NDivMod:
		if n.NumInputs == 3 {
			return GvnKey{Kind: NDivMod, In0: n.Inputs[0], In1: n.Inputs[1], In2: n.Inputs[2]}, true
		}
	case NAdd, NSub, NMul, NDiv, NAnd, NOr, NXor, NShl, NShr, NCmpLT, NCmpEQ:
		if n.NumInputs == 3 {
			a, b := n.Inputs[1], n.Inputs[2]
			if isCommutative(n.Kind) && b < a {
				a, b = b, a
			}
			return GvnKey{Kind: n.Kind, In0: n.Inputs[0], In1: a, In2: b}, true
		}
	}
	return GvnKey{}, false
}

func hashGvnKey(k GvnKey) uint32 {
	var h uint32 = 2166136261
	h ^= uint32(k.Kind) | (uint32(k.ProjIdx) << 8)
	h *= 16777619
	h ^= uint32(k.Const)
	h *= 16777619
	h ^= uint32(k.Const >> 32)
	h *= 16777619
	h ^= uint32(k.In0)
	h *= 16777619
	h ^= uint32(k.In1)
	h *= 16777619
	h ^= uint32(k.In2)
	h *= 16777619
	return h
}

func gvnLookupOrInsert(g *Graph, k GvnKey, id int32) (int32, bool) {
	slot := hashGvnKey(k) & (GvnCap - 1)
	for step := 0; step < GvnCap; step++ {
		e := &gOpt.Gvn[slot]
		if !e.Used {
			e.Used = true
			e.Key = k
			e.NodeID = id
			return id, false
		}
		if e.Key == k {
			if e.NodeID != id && g.Nodes[e.NodeID].Kind != NDead {
				return e.NodeID, true
			}
			e.NodeID = id
			return id, false
		}
		slot = (slot + 1) & (GvnCap - 1)
	}
	return id, false
}

func optPush(g *Graph, wLen *int, id int32) {
	if id >= 0 && id < MaxNodes && !gOpt.InWork[id] && g.Nodes[id].Kind != NDead && *wLen < MaxNodes*2 {
		gOpt.InWork[id] = true
		gOpt.Work[*wLen] = id
		*wLen++
	}
}

func optPushUsers(g *Graph, wLen *int, id int32) {
	n := &g.Nodes[id]
	for i := uint8(0); i < n.NumUsers; i++ {
		optPush(g, wLen, n.Users[i])
	}
}

// Run iterative Peephole Idealization + Global Value Numbering (GVN).
func IdealizeAndGVN(g *Graph) OptStats {
	var stats OptStats
	for i := 0; i < MaxNodes; i++ {
		gOpt.InWork[i] = false
	}
	for i := 0; i < GvnCap; i++ {
		gOpt.Gvn[i].Used = false
	}

	wLen := 0
	for i := int32(0); i < g.NumNodes; i++ {
		if g.Nodes[i].Kind != NDead {
			optPush(g, &wLen, i)
		}
	}

	steps := 0
	for wLen > 0 && steps < 2048 {
		steps++
		wLen--
		id := gOpt.Work[wLen]
		gOpt.InWork[id] = false
		n := &g.Nodes[id]
		if n.Kind == NDead {
			continue
		}

		// Canonicalize commutative inputs
		if n.NumInputs == 3 && isCommutative(n.Kind) {
			a, b := n.Inputs[1], n.Inputs[2]
			aConst := a >= 0 && g.Nodes[a].Kind == NConst
			bConst := b >= 0 && g.Nodes[b].Kind == NConst
			if (aConst && !bConst) || (aConst == bConst && b < a) {
				n.Inputs[1] = b
				n.Inputs[2] = a
			}
		}

		replaced := int32(-1)
		switch n.Kind {
		case NAdd, NSub, NMul, NDiv, NAnd, NOr, NXor, NShl, NShr, NCmpLT, NCmpEQ:
			a, b := n.Inputs[1], n.Inputs[2]
			na, nb := &g.Nodes[a], &g.Nodes[b]
			if na.Kind == NConst && nb.Kind == NConst {
				if val, ok := evalBinConst(n.Kind, na.ConstVal, nb.ConstVal); ok {
					replaced = g.New0(NConst, val, 0)
					optPush(g, &wLen, replaced)
					stats.ConstantFolds++
					break
				}
			}
			switch n.Kind {
			case NAdd:
				if nb.Kind == NConst && nb.ConstVal == 0 {
					replaced = a
					stats.AlgebraicIdent++
				} else if na.Kind == NAdd && g.Nodes[na.Inputs[2]].Kind == NConst && nb.Kind == NConst {
					sumC := g.New0(NConst, g.Nodes[na.Inputs[2]].ConstVal+nb.ConstVal, 0)
					optPush(g, &wLen, sumC)
					replaced = g.New3(NAdd, 0, 0, -1, na.Inputs[1], sumC)
					optPush(g, &wLen, replaced)
					stats.AlgebraicIdent++
				}
			case NSub:
				if nb.Kind == NConst && nb.ConstVal == 0 {
					replaced = a
					stats.AlgebraicIdent++
				} else if a == b {
					replaced = g.New0(NConst, 0, 0)
					optPush(g, &wLen, replaced)
					stats.AlgebraicIdent++
				}
			case NMul:
				if nb.Kind == NConst && nb.ConstVal == 0 {
					replaced = b
					stats.AlgebraicIdent++
				} else if nb.Kind == NConst && nb.ConstVal == 1 {
					replaced = a
					stats.AlgebraicIdent++
				} else if nb.Kind == NConst {
					if sh, ok := isPowerOfTwo(nb.ConstVal); ok && sh > 0 {
						shC := g.New0(NConst, sh, 0)
						optPush(g, &wLen, shC)
						replaced = g.New3(NShl, 0, 0, -1, a, shC)
						optPush(g, &wLen, replaced)
						stats.AlgebraicIdent++
					}
				}
			case NXor:
				if nb.Kind == NConst && nb.ConstVal == 0 {
					replaced = a
					stats.AlgebraicIdent++
				} else if a == b {
					replaced = g.New0(NConst, 0, 0)
					optPush(g, &wLen, replaced)
					stats.AlgebraicIdent++
				}
			case NAnd:
				if nb.Kind == NConst && nb.ConstVal == 0 {
					replaced = b
					stats.AlgebraicIdent++
				} else if a == b {
					replaced = a
					stats.AlgebraicIdent++
				}
			case NShl, NShr:
				if nb.Kind == NConst && nb.ConstVal == 0 {
					replaced = a
					stats.AlgebraicIdent++
				}
			}

		case NPhi:
			if n.NumInputs == 3 && n.Inputs[1] == n.Inputs[2] && n.Inputs[1] >= 0 {
				replaced = n.Inputs[1]
				stats.AlgebraicIdent++
			}

		case NProj:
			dmID := n.Inputs[0]
			if dmID >= 0 && g.Nodes[dmID].Kind == NDivMod {
				a := g.Nodes[dmID].Inputs[1]
				b := g.Nodes[dmID].Inputs[2]
				if g.Nodes[a].Kind == NConst && g.Nodes[b].Kind == NConst && g.Nodes[b].ConstVal != 0 {
					va, vb := g.Nodes[a].ConstVal, g.Nodes[b].ConstVal
					cv := va / vb
					if n.ProjIdx == 1 {
						cv = va % vb
					}
					replaced = g.New0(NConst, cv, 0)
					optPush(g, &wLen, replaced)
					stats.ConstantFolds++
				}
			}

		case NIf:
			condID := n.Inputs[1]
			if condID >= 0 && g.Nodes[condID].Kind == NConst {
				takeTrue := g.Nodes[condID].ConstVal != 0
				var liveProj, deadProj int32 = -1, -1
				for ui := uint8(0); ui < n.NumUsers; ui++ {
					u := n.Users[ui]
					if g.Nodes[u].Kind == NIfTrue {
						if takeTrue {
							liveProj = u
						} else {
							deadProj = u
						}
					} else if g.Nodes[u].Kind == NIfFalse {
						if !takeTrue {
							liveProj = u
						} else {
							deadProj = u
						}
					}
				}
				if liveProj >= 0 && deadProj >= 0 {
					ctrlIn := n.Inputs[0]
					var dUsers [MaxUsers]int32
					dc := g.Nodes[deadProj].NumUsers
					for ui := uint8(0); ui < dc; ui++ {
						dUsers[ui] = g.Nodes[deadProj].Users[ui]
					}
					for ui := uint8(0); ui < dc; ui++ {
						du := dUsers[ui]
						if g.Nodes[du].Kind == NRegion && g.Nodes[du].NumInputs == 2 {
							otherSlot := 1
							if g.Nodes[du].Inputs[1] == deadProj {
								otherSlot = 0
							}
							surviving := g.Nodes[du].Inputs[otherSlot]
							survivingValIdx := otherSlot + 1
							var rUsers [MaxUsers]int32
							rc := g.Nodes[du].NumUsers
							for rui := uint8(0); rui < rc; rui++ {
								rUsers[rui] = g.Nodes[du].Users[rui]
							}
							for rui := uint8(0); rui < rc; rui++ {
								ru := rUsers[rui]
								if g.Nodes[ru].Kind == NPhi && g.Nodes[ru].NumInputs == 3 {
									liveVal := g.Nodes[ru].Inputs[survivingValIdx]
									optPushUsers(g, &wLen, ru)
									g.ReplaceAllUses(ru, liveVal)
									g.KillNode(ru)
								}
							}
							if surviving == liveProj {
								surviving = ctrlIn
							}
							optPushUsers(g, &wLen, du)
							g.ReplaceAllUses(du, surviving)
							g.KillNode(du)
						}
					}
					optPushUsers(g, &wLen, liveProj)
					g.ReplaceAllUses(liveProj, ctrlIn)
					g.KillNode(liveProj)
					g.KillNode(deadProj)
					g.KillNode(id)
					stats.DeadBranchesPruned++
					continue
				}
			}
		}

		if replaced >= 0 && replaced != id {
			optPushUsers(g, &wLen, id)
			g.ReplaceAllUses(id, replaced)
			g.KillNode(id)
			continue
		}

		if key, ok := makeGvnKey(n); ok {
			if existing, hit := gvnLookupOrInsert(g, key, id); hit {
				optPushUsers(g, &wLen, id)
				g.ReplaceAllUses(id, existing)
				g.KillNode(id)
				stats.GvnHits++
				continue
			}
		}
	}

	return stats
}
