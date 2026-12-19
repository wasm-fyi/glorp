package main

import (
	"encoding/binary"
	"sort"
)

type ScevKind uint8

const (
	ScevConst ScevKind = iota
	ScevParam
	ScevAdd
	ScevMul
	ScevSExt
	ScevZExt
	ScevAddRec
	ScevUnknown
)

type ScevNode struct {
	Kind     ScevKind
	ConstVal int64
	ParamID  uint16
	LoopID   uint16
	FromBits uint8
	ToBits   uint8
	NSW      bool
	NUW      bool
	Ops      [4]int32
	NumOps   uint8
}

const MaxScevNodes = 512

type ScevContext struct {
	Nodes    [MaxScevNodes]ScevNode
	NumNodes int32
}

func (ctx *ScevContext) Reset() {
	ctx.NumNodes = 0
}

func (ctx *ScevContext) intern(n ScevNode) int32 {
	for i := int32(0); i < ctx.NumNodes; i++ {
		o := &ctx.Nodes[i]
		if o.Kind == n.Kind && o.ConstVal == n.ConstVal && o.ParamID == n.ParamID &&
			o.LoopID == n.LoopID && o.FromBits == n.FromBits && o.ToBits == n.ToBits &&
			o.NumOps == n.NumOps {
			eq := true
			for k := uint8(0); k < n.NumOps; k++ {
				if o.Ops[k] != n.Ops[k] {
					eq = false
					break
				}
			}
			if eq {
				if n.NSW {
					o.NSW = true
				}
				if n.NUW {
					o.NUW = true
				}
				return i
			}
		}
	}
	if ctx.NumNodes >= MaxScevNodes {
		return 0
	}
	id := ctx.NumNodes
	ctx.Nodes[id] = n
	ctx.NumNodes++
	return id
}

func (ctx *ScevContext) Const(v int64) int32 {
	return ctx.intern(ScevNode{Kind: ScevConst, ConstVal: v, NSW: true, NUW: true})
}

func (ctx *ScevContext) Param(p uint16) int32 {
	return ctx.intern(ScevNode{Kind: ScevParam, ParamID: p})
}

func (ctx *ScevContext) Unknown(tag uint16) int32 {
	return ctx.intern(ScevNode{Kind: ScevUnknown, ParamID: tag})
}

func (ctx *ScevContext) IsLoopInvariant(id int32, loopID uint16) bool {
	n := &ctx.Nodes[id]
	switch n.Kind {
	case ScevConst, ScevParam:
		return true
	case ScevUnknown:
		return false
	case ScevAddRec:
		if n.LoopID == loopID {
			return false
		}
		for i := uint8(0); i < n.NumOps; i++ {
			if !ctx.IsLoopInvariant(n.Ops[i], loopID) {
				return false
			}
		}
		return true
	default:
		for i := uint8(0); i < n.NumOps; i++ {
			if !ctx.IsLoopInvariant(n.Ops[i], loopID) {
				return false
			}
		}
		return true
	}
}

func signExtendBits(v int64, bits uint8) int64 {
	if bits >= 64 || bits == 0 {
		return v
	}
	shift := uint(64 - bits)
	return (v << shift) >> shift
}

func zeroExtendBits(v int64, bits uint8) int64 {
	if bits >= 64 || bits == 0 {
		return v
	}
	mask := (uint64(1) << uint(bits)) - 1
	return int64(uint64(v) & mask)
}

func (ctx *ScevContext) SExt(x int32, fromBits, toBits uint8) int32 {
	nx := ctx.Nodes[x]
	if nx.Kind == ScevConst {
		return ctx.Const(signExtendBits(nx.ConstVal, fromBits))
	}
	if nx.Kind == ScevAddRec && nx.NSW {
		var newOps [4]int32
		for i := uint8(0); i < nx.NumOps; i++ {
			newOps[i] = ctx.SExt(nx.Ops[i], fromBits, toBits)
		}
		return ctx.AddRec(nx.LoopID, newOps[:nx.NumOps], true, nx.NUW)
	}
	var node ScevNode
	node.Kind = ScevSExt
	node.FromBits = fromBits
	node.ToBits = toBits
	node.Ops[0] = x
	node.NumOps = 1
	return ctx.intern(node)
}

func (ctx *ScevContext) ZExt(x int32, fromBits, toBits uint8) int32 {
	nx := ctx.Nodes[x]
	if nx.Kind == ScevConst {
		return ctx.Const(zeroExtendBits(nx.ConstVal, fromBits))
	}
	if nx.Kind == ScevAddRec && nx.NUW {
		var newOps [4]int32
		for i := uint8(0); i < nx.NumOps; i++ {
			newOps[i] = ctx.ZExt(nx.Ops[i], fromBits, toBits)
		}
		return ctx.AddRec(nx.LoopID, newOps[:nx.NumOps], nx.NSW, true)
	}
	var node ScevNode
	node.Kind = ScevZExt
	node.FromBits = fromBits
	node.ToBits = toBits
	node.Ops[0] = x
	node.NumOps = 1
	return ctx.intern(node)
}

func (ctx *ScevContext) AddRec(loopID uint16, ops []int32, nsw, nuw bool) int32 {
	// Trim trailing zero steps
	end := len(ops)
	for end > 1 && ctx.Nodes[ops[end-1]].Kind == ScevConst && ctx.Nodes[ops[end-1]].ConstVal == 0 {
		end--
	}
	if end == 1 {
		return ops[0]
	}
	if end > 4 {
		end = 4
	}
	var node ScevNode
	node.Kind = ScevAddRec
	node.LoopID = loopID
	node.NSW = nsw
	node.NUW = nuw
	node.NumOps = uint8(end)
	for i := 0; i < end; i++ {
		node.Ops[i] = ops[i]
	}
	return ctx.intern(node)
}

func (ctx *ScevContext) Add(a, b int32) int32 {
	na := ctx.Nodes[a]
	nb := ctx.Nodes[b]

	if na.Kind == ScevConst && na.ConstVal == 0 {
		return b
	}
	if nb.Kind == ScevConst && nb.ConstVal == 0 {
		return a
	}
	if na.Kind == ScevConst && nb.Kind == ScevConst {
		return ctx.Const(na.ConstVal + nb.ConstVal)
	}

	// Merge two AddRecs on the same loop
	if na.Kind == ScevAddRec && nb.Kind == ScevAddRec && na.LoopID == nb.LoopID {
		maxLen := int(na.NumOps)
		if int(nb.NumOps) > maxLen {
			maxLen = int(nb.NumOps)
		}
		var ops [4]int32
		for i := 0; i < maxLen; i++ {
			va := ctx.Const(0)
			vb := ctx.Const(0)
			if i < int(na.NumOps) {
				va = na.Ops[i]
			}
			if i < int(nb.NumOps) {
				vb = nb.Ops[i]
			}
			ops[i] = ctx.Add(va, vb)
		}
		return ctx.AddRec(na.LoopID, ops[:maxLen], na.NSW && nb.NSW, na.NUW && nb.NUW)
	}

	// Fold loop-invariant term into AddRec base: {base,+,step} + inv => {base+inv,+,step}
	if na.Kind == ScevAddRec && ctx.IsLoopInvariant(b, na.LoopID) {
		var ops [4]int32
		for i := 0; i < int(na.NumOps); i++ {
			ops[i] = na.Ops[i]
		}
		ops[0] = ctx.Add(ops[0], b)
		return ctx.AddRec(na.LoopID, ops[:na.NumOps], na.NSW, na.NUW)
	}
	if nb.Kind == ScevAddRec && ctx.IsLoopInvariant(a, nb.LoopID) {
		var ops [4]int32
		for i := 0; i < int(nb.NumOps); i++ {
			ops[i] = nb.Ops[i]
		}
		ops[0] = ctx.Add(a, ops[0])
		return ctx.AddRec(nb.LoopID, ops[:nb.NumOps], nb.NSW, nb.NUW)
	}

	// Flatten Add + Const
	if na.Kind == ScevAdd && nb.Kind == ScevConst {
		if ctx.Nodes[na.Ops[0]].Kind == ScevConst {
			c := ctx.Const(ctx.Nodes[na.Ops[0]].ConstVal + nb.ConstVal)
			return ctx.Add(c, na.Ops[1])
		}
	}

	// Canonicalize operand order (Const first, then by ID)
	pair := []int{int(a), int(b)}
	sort.Slice(pair, func(i, j int) bool {
		ki := ctx.Nodes[pair[i]].Kind
		kj := ctx.Nodes[pair[j]].Kind
		if (ki == ScevConst) != (kj == ScevConst) {
			return ki == ScevConst
		}
		return pair[i] < pair[j]
	})
	var node ScevNode
	node.Kind = ScevAdd
	node.Ops[0] = int32(pair[0])
	node.Ops[1] = int32(pair[1])
	node.NumOps = 2
	return ctx.intern(node)
}

func (ctx *ScevContext) Mul(a, b int32) int32 {
	na := ctx.Nodes[a]
	nb := ctx.Nodes[b]

	if (na.Kind == ScevConst && na.ConstVal == 0) || (nb.Kind == ScevConst && nb.ConstVal == 0) {
		return ctx.Const(0)
	}
	if na.Kind == ScevConst && na.ConstVal == 1 {
		return b
	}
	if nb.Kind == ScevConst && nb.ConstVal == 1 {
		return a
	}
	if na.Kind == ScevConst && nb.Kind == ScevConst {
		return ctx.Const(na.ConstVal * nb.ConstVal)
	}

	// Distribute loop-invariant multiplier into AddRec: c * {a0,+,a1,...} -> {c*a0,+,c*a1,...}
	if na.Kind == ScevAddRec && ctx.IsLoopInvariant(b, na.LoopID) {
		var ops [4]int32
		for i := 0; i < int(na.NumOps); i++ {
			ops[i] = ctx.Mul(na.Ops[i], b)
		}
		return ctx.AddRec(na.LoopID, ops[:na.NumOps], na.NSW, na.NUW)
	}
	if nb.Kind == ScevAddRec && ctx.IsLoopInvariant(a, nb.LoopID) {
		var ops [4]int32
		for i := 0; i < int(nb.NumOps); i++ {
			ops[i] = ctx.Mul(a, nb.Ops[i])
		}
		return ctx.AddRec(nb.LoopID, ops[:nb.NumOps], nb.NSW, nb.NUW)
	}

	// Product of two affine AddRecs on the same loop:
	// {a0,+,a1} * {b0,+,b1} = {a0*b0, +, a0*b1 + a1*b0 + a1*b1, +, 2*a1*b1}
	if na.Kind == ScevAddRec && nb.Kind == ScevAddRec && na.LoopID == nb.LoopID && na.NumOps == 2 && nb.NumOps == 2 {
		c0 := ctx.Mul(na.Ops[0], nb.Ops[0])
		t1 := ctx.Mul(na.Ops[0], nb.Ops[1])
		t2 := ctx.Mul(na.Ops[1], nb.Ops[0])
		t3 := ctx.Mul(na.Ops[1], nb.Ops[1])
		c1 := ctx.Add(ctx.Add(t1, t2), t3)
		c2 := ctx.Mul(ctx.Const(2), t3)
		return ctx.AddRec(na.LoopID, []int32{c0, c1, c2}, na.NSW && nb.NSW, na.NUW && nb.NUW)
	}

	pair := []int{int(a), int(b)}
	sort.Slice(pair, func(i, j int) bool {
		ki := ctx.Nodes[pair[i]].Kind
		kj := ctx.Nodes[pair[j]].Kind
		if (ki == ScevConst) != (kj == ScevConst) {
			return ki == ScevConst
		}
		return pair[i] < pair[j]
	})
	var node ScevNode
	node.Kind = ScevMul
	node.Ops[0] = int32(pair[0])
	node.Ops[1] = int32(pair[1])
	node.NumOps = 2
	return ctx.intern(node)
}

func binom(n, k int64) int64 {
	if k < 0 || k > n {
		return 0
	}
	if k == 0 || k == n {
		return 1
	}
	if k == 1 {
		return n
	}
	if k == 2 {
		return n * (n - 1) / 2
	}
	if k == 3 {
		return n * (n - 1) * (n - 2) / 6
	}
	res := int64(1)
	for i := int64(1); i <= k; i++ {
		res = res * (n - k + i) / i
	}
	return res
}

// Evaluate closed-form SCEV at iteration vector `loopIters` and `params`.
func (ctx *ScevContext) EvalAt(id int32, loopIters []int64, params []int64) int64 {
	n := &ctx.Nodes[id]
	switch n.Kind {
	case ScevConst:
		return n.ConstVal
	case ScevParam:
		return params[n.ParamID]
	case ScevAdd:
		return ctx.EvalAt(n.Ops[0], loopIters, params) + ctx.EvalAt(n.Ops[1], loopIters, params)
	case ScevMul:
		return ctx.EvalAt(n.Ops[0], loopIters, params) * ctx.EvalAt(n.Ops[1], loopIters, params)
	case ScevSExt:
		return signExtendBits(ctx.EvalAt(n.Ops[0], loopIters, params), n.FromBits)
	case ScevZExt:
		return zeroExtendBits(ctx.EvalAt(n.Ops[0], loopIters, params), n.FromBits)
	case ScevAddRec:
		k := loopIters[n.LoopID]
		var sum int64
		for i := uint8(0); i < n.NumOps; i++ {
			c := ctx.EvalAt(n.Ops[i], loopIters, params)
			sum += c * binom(k, int64(i))
		}
		return sum
	default:
		return 0
	}
}

func (ctx *ScevContext) HashNode(id int32) uint64 {
	var buf [32]byte
	n := &ctx.Nodes[id]
	buf[0] = byte(n.Kind)
	buf[1] = n.FromBits
	buf[2] = n.ToBits
	buf[3] = n.NumOps
	binary.LittleEndian.PutUint64(buf[4:12], uint64(n.ConstVal))
	binary.LittleEndian.PutUint16(buf[12:14], n.LoopID)
	binary.LittleEndian.PutUint16(buf[14:16], n.ParamID)
	for i := uint8(0); i < n.NumOps; i++ {
		binary.LittleEndian.PutUint32(buf[16+i*4:20+i*4], uint32(n.Ops[i]))
	}
	var h uint64 = 0xcbf29ce484222325
	for _, b := range buf {
		h ^= uint64(b)
		h *= 0x100000001b3
	}
	return h
}
