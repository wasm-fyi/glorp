package main

import "strings"

type MemoKey struct {
	RuleID    uint16
	InputHash uint64
}

type BacktrackFrame struct {
	SavedRegs [32]*JsonNode
	ValidMask uint32
}

type RegoVM struct {
	Plans      []*RegoPlan
	Trie       *PolicyTrieNode
	Memo       map[MemoKey]*JsonNode
	MemoHits   uint64
	MemoMisses uint64
	Steps      uint64
	Backtracks uint64
}

func NewRegoVM(plans []*RegoPlan, trie *PolicyTrieNode) *RegoVM {
	return &RegoVM{
		Plans: plans,
		Trie:  trie,
		Memo:  make(map[MemoKey]*JsonNode),
	}
}

type execEnv struct {
	vm        *RegoVM
	regs      [32]*JsonNode
	boundMask uint32
	results   []*JsonNode
	retVal    *JsonNode
}

func (e *execEnv) snapshot() BacktrackFrame {
	return BacktrackFrame{SavedRegs: e.regs, ValidMask: e.boundMask}
}

func (e *execEnv) restore(f BacktrackFrame) {
	e.regs = f.SavedRegs
	e.boundMask = f.ValidMask
}

func (e *execEnv) evalBlock(stmts []RegoStmt) bool {
	for i := range stmts {
		e.vm.Steps++
		st := &stmts[i]
		switch st.Op {
		case OpAssignVar:
			e.regs[st.Dst&31] = e.regs[st.Src&31]
			e.boundMask |= 1 << (st.Dst & 31)
		case OpAssignVarOnce:
			d := st.Dst & 31
			v := e.regs[st.Src&31]
			if (e.boundMask & (1 << d)) != 0 {
				if !e.regs[d].Equals(v) {
					e.vm.Backtracks++
					return false
				}
			} else {
				e.regs[d] = v
				e.boundMask |= 1 << d
			}
		case OpMakeNull:
			e.regs[st.Dst&31] = &JsonNode{Kind: JNull}
			e.boundMask |= 1 << (st.Dst & 31)
		case OpMakeBool:
			e.regs[st.Dst&31] = &JsonNode{Kind: JBool, Bool: st.ImmBool}
			e.boundMask |= 1 << (st.Dst & 31)
		case OpMakeInt:
			e.regs[st.Dst&31] = &JsonNode{Kind: JInt, Int: st.ImmInt}
			e.boundMask |= 1 << (st.Dst & 31)
		case OpMakeStr:
			e.regs[st.Dst&31] = &JsonNode{Kind: JStr, Str: st.Key}
			e.boundMask |= 1 << (st.Dst & 31)
		case OpMakeArray:
			e.regs[st.Dst&31] = &JsonNode{Kind: JArray, Arr: make([]*JsonNode, 0, 4)}
			e.boundMask |= 1 << (st.Dst & 31)
		case OpMakeObject:
			e.regs[st.Dst&31] = &JsonNode{Kind: JObject, Obj: make([]JsonField, 0, 4)}
			e.boundMask |= 1 << (st.Dst & 31)
		case OpMakeSet:
			e.regs[st.Dst&31] = &JsonNode{Kind: JSet, Arr: make([]*JsonNode, 0, 4)}
			e.boundMask |= 1 << (st.Dst & 31)
		case OpDot:
			src := e.regs[st.Src&31]
			var child *JsonNode
			if src != nil && src.Kind == JObject {
				child = src.Get(st.Key)
			} else if src != nil && src.Kind == JArray {
				idx := int(st.ImmInt)
				if idx >= 0 && idx < len(src.Arr) {
					child = src.Arr[idx]
				}
			}
			if child == nil {
				e.vm.Backtracks++
				return false
			}
			e.regs[st.Dst&31] = child
			e.boundMask |= 1 << (st.Dst & 31)
		case OpScan:
			col := e.regs[st.Src&31]
			if col == nil {
				e.vm.Backtracks++
				return false
			}
			snap := e.snapshot()
			switch col.Kind {
			case JArray, JSet:
				for idx, el := range col.Arr {
					e.restore(snap)
					e.regs[st.Src2&31] = &JsonNode{Kind: JInt, Int: int64(idx)}
					e.regs[st.Dst&31] = el
					e.boundMask |= (1 << (st.Src2 & 31)) | (1 << (st.Dst & 31))
					_ = e.evalBlock(st.Block)
				}
			case JObject:
				for _, kv := range col.Obj {
					e.restore(snap)
					e.regs[st.Src2&31] = &JsonNode{Kind: JStr, Str: kv.Key}
					e.regs[st.Dst&31] = kv.Val
					e.boundMask |= (1 << (st.Src2 & 31)) | (1 << (st.Dst & 31))
					_ = e.evalBlock(st.Block)
				}
			default:
				e.vm.Backtracks++
				return false
			}
		case OpEqual:
			a := e.regs[st.Src&31]
			b := e.regs[st.Src2&31]
			if a == nil || b == nil || !a.Equals(b) {
				e.vm.Backtracks++
				return false
			}
		case OpNotEqual:
			a := e.regs[st.Src&31]
			b := e.regs[st.Src2&31]
			if a != nil && b != nil && a.Equals(b) {
				e.vm.Backtracks++
				return false
			}
		case OpLt:
			a := e.regs[st.Src&31]
			b := e.regs[st.Src2&31]
			if a == nil || b == nil || a.Kind != JInt || b.Kind != JInt || a.Int >= b.Int {
				e.vm.Backtracks++
				return false
			}
		case OpGte:
			a := e.regs[st.Src&31]
			b := e.regs[st.Src2&31]
			if a == nil || b == nil || a.Kind != JInt || b.Kind != JInt || a.Int < b.Int {
				e.vm.Backtracks++
				return false
			}
		case OpHasPrefix:
			a := e.regs[st.Src&31]
			if a == nil || a.Kind != JStr || !strings.HasPrefix(a.Str, st.Key) {
				e.vm.Backtracks++
				return false
			}
		case OpSetAdd:
			setNode := e.regs[st.Dst&31]
			el := e.regs[st.Src&31]
			if setNode != nil && setNode.Kind == JSet && el != nil {
				setNode.SetAdd(el)
			}
		case OpObjectInsert:
			obj := e.regs[st.Dst&31]
			kNode := e.regs[st.Src&31]
			vNode := e.regs[st.Src2&31]
			if obj != nil && obj.Kind == JObject && kNode != nil && kNode.Kind == JStr && vNode != nil {
				obj.Obj = append(obj.Obj, JsonField{Key: kNode.Str, Val: vNode})
			}
		case OpArrayAppend:
			arr := e.regs[st.Dst&31]
			el := e.regs[st.Src&31]
			if arr != nil && arr.Kind == JArray && el != nil {
				arr.Arr = append(arr.Arr, el)
			}
		case OpCheckLenGte:
			col := e.regs[st.Src&31]
			n := 0
			if col != nil {
				if col.Kind == JArray || col.Kind == JSet {
					n = len(col.Arr)
				} else if col.Kind == JObject {
					n = len(col.Obj)
				}
			}
			if int64(n) < st.ImmInt {
				e.vm.Backtracks++
				return false
			}
		case OpCallRule:
			arg := e.regs[st.Src&31]
			res := e.vm.EvalRuleMemo(st.RuleID, arg, e.regs[1])
			e.regs[st.Dst&31] = res
			e.boundMask |= 1 << (st.Dst & 31)
		case OpResultSetAdd:
			if e.regs[st.Src&31] != nil {
				e.results = append(e.results, e.regs[st.Src&31])
			}
		case OpReturnLocal:
			e.retVal = e.regs[st.Src&31]
			return true
		}
	}
	return true
}

func (vm *RegoVM) EvalRuleMemo(ruleID uint16, input *JsonNode, data *JsonNode) *JsonNode {
	var inHash uint64
	if input != nil {
		inHash = input.Hash
	}
	mk := MemoKey{RuleID: ruleID, InputHash: inHash}
	if cached, ok := vm.Memo[mk]; ok {
		vm.MemoHits++
		return cached
	}
	vm.MemoMisses++

	if int(ruleID) >= len(vm.Plans) {
		return &JsonNode{Kind: JNull}
	}
	env := execEnv{
		vm:        vm,
		boundMask: 0x3,
	}
	env.regs[0] = input
	env.regs[1] = data
	ok := env.evalBlock(vm.Plans[ruleID].Stmts)
	res := env.retVal
	if !ok || res == nil {
		res = &JsonNode{Kind: JBool, Bool: false}
	}
	res.ComputeHash()
	vm.Memo[mk] = res
	return res
}

func (vm *RegoVM) EvaluatePolicy(input *JsonNode, data *JsonNode) []*JsonNode {
	var matchedPlans []uint16
	vm.Trie.Match(input, &matchedPlans)
	if len(matchedPlans) == 0 {
		matchedPlans = []uint16{0}
	}
	var allResults []*JsonNode
	for _, pid := range matchedPlans {
		if int(pid) >= len(vm.Plans) {
			continue
		}
		env := execEnv{
			vm:        vm,
			boundMask: 0x3,
		}
		env.regs[0] = input
		env.regs[1] = data
		env.evalBlock(vm.Plans[pid].Stmts)
		allResults = append(allResults, env.results...)
	}
	return allResults
}
