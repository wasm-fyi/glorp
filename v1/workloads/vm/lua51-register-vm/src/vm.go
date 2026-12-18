package main

import "math"

// Authentic Lua 5.1 Register-Window Bytecode Interpreter with Open/Closed Upvalues & Metamethods.

const (
	MAX_STACK_SLOTS = 2048
	MAX_CALL_DEPTH  = 96
)

const (
	BUILTIN_SETMETATABLE int8 = 1
	BUILTIN_GETMETATABLE int8 = 2
	BUILTIN_RAWGET       int8 = 3
	BUILTIN_RAWSET       int8 = 4
)

type CallInfo struct {
	base      int32 // register 0 index in vm.stack
	funcIdx   int32 // stack index of the called closure
	closureID int32
	pc        int32
	nResults  int32 // expected result count (-1 = LUA_MULTRET)
}

type LuaVM struct {
	// Interned string pool
	strCount   int32
	strBytePos int32
	strings    [MAX_STRINGS]LuaString
	strBytes   [MAX_STR_BYTES]byte

	// Well-known metamethod event string IDs
	tmIndex    int32
	tmNewIndex int32
	tmAdd      int32
	tmSub      int32
	tmMul      int32
	tmUnm      int32
	tmEq       int32
	tmLt       int32
	tmCall     int32

	// Prototype bytecode & constant pools
	protoCount   int32
	protos       [MAX_PROTOS]Proto
	codePos      int32
	codePool     [MAX_CODE_WORDS]uint32
	constPos     int32
	constPool    [MAX_CONSTS]Value
	subProtoPos  int32
	subProtoPool [MAX_SUBPROTOS]int32

	// Managed GC heaps (resettable, zero Go heap allocations)
	tables    [MAX_TABLES]LuaTable
	freeTable int32
	closures    [MAX_CLOSURES]Closure
	freeClosure int32
	upvals    [MAX_UPVALS]Upval
	freeUpval int32

	// Open upvalue linked list (sorted descending by stackIdx)
	openUpvals int32

	// Tri-color incremental GC state
	gcState        GCState
	currentWhite   uint8
	sweepDeadWhite uint8
	sweepPos       int32
	gcDebt         int32
	grayTop        int32
	grayList       [MAX_GRAY_LIST]GCRef
	grayAgainTop   int32
	grayAgain      [MAX_GRAY_LIST]int32

	// Execution stack & frames
	stack     [MAX_STACK_SLOTS]Value
	stackTop  int32
	callStack [MAX_CALL_DEPTH]CallInfo
	ciCount   int32
	globals   int32

	// Telemetry
	instrCount    uint64
	tableRehashes uint64
	metamethods   uint64
	upvalsClosed  uint64
	liveTables    int32
	liveClosures  int32
	liveUpvals    int32
	totalAllocs   uint64
	totalFreed    uint64
	gcSteps       uint64
	gcCycles      uint64
	gcBarriers    uint64
	fault         bool
}

func (vm *LuaVM) reset() {
	vm.strCount = 1 // 0 = null string
	vm.strBytePos = 0
	vm.protoCount = 1 // 0 = unused
	vm.codePos = 0
	vm.constPos = 0
	vm.subProtoPos = 0

	// Initialize free lists (slot 0 reserved as null handle)
	vm.freeTable = 1
	for i := int32(1); i < MAX_TABLES; i++ {
		vm.tables[i].inUse = false
		if i+1 < MAX_TABLES {
			vm.tables[i].nextFree = i + 1
		} else {
			vm.tables[i].nextFree = 0
		}
	}
	vm.freeClosure = 1
	for i := int32(1); i < MAX_CLOSURES; i++ {
		vm.closures[i].inUse = false
		if i+1 < MAX_CLOSURES {
			vm.closures[i].nextFree = i + 1
		} else {
			vm.closures[i].nextFree = 0
		}
	}
	vm.freeUpval = 1
	for i := int32(1); i < MAX_UPVALS; i++ {
		vm.upvals[i].inUse = false
		if i+1 < MAX_UPVALS {
			vm.upvals[i].nextFree = i + 1
		} else {
			vm.upvals[i].nextFree = 0
		}
	}

	vm.openUpvals = 0
	vm.gcState = GCSPause
	vm.currentWhite = GCWhite0
	vm.sweepDeadWhite = GCWhite1
	vm.sweepPos = 1
	vm.gcDebt = 0
	vm.grayTop = 0
	vm.grayAgainTop = 0

	for i := 0; i < MAX_STACK_SLOTS; i++ {
		vm.stack[i] = nilVal()
	}
	vm.stackTop = 0
	vm.ciCount = 0

	vm.instrCount = 0
	vm.tableRehashes = 0
	vm.metamethods = 0
	vm.upvalsClosed = 0
	vm.liveTables = 0
	vm.liveClosures = 0
	vm.liveUpvals = 0
	vm.totalAllocs = 0
	vm.totalFreed = 0
	vm.gcSteps = 0
	vm.gcCycles = 0
	vm.gcBarriers = 0
	vm.fault = false

	// Intern metamethod names
	vm.tmIndex = vm.internString("__index")
	vm.tmNewIndex = vm.internString("__newindex")
	vm.tmAdd = vm.internString("__add")
	vm.tmSub = vm.internString("__sub")
	vm.tmMul = vm.internString("__mul")
	vm.tmUnm = vm.internString("__unm")
	vm.tmEq = vm.internString("__eq")
	vm.tmLt = vm.internString("__lt")
	vm.tmCall = vm.internString("__call")

	// Allocate global environment table and install builtins
	vm.globals = vm.allocTable(0, 16)
	vm.registerBuiltin("setmetatable", BUILTIN_SETMETATABLE)
	vm.registerBuiltin("getmetatable", BUILTIN_GETMETATABLE)
	vm.registerBuiltin("rawget", BUILTIN_RAWGET)
	vm.registerBuiltin("rawset", BUILTIN_RAWSET)
}

func (vm *LuaVM) registerBuiltin(name string, bid int8) {
	pid := vm.protoCount
	vm.protoCount++
	vm.protos[pid] = Proto{builtinID: bid}
	cid := vm.allocClosure(pid, 0)
	vm.rawSet(vm.globals, strVal(vm.internString(name)), closVal(cid))
}

func (vm *LuaVM) allocClosure(pid int32, nUpv int32) int32 {
	vm.gcStepCheck()
	if vm.freeClosure == 0 {
		vm.gcFullCycle()
	}
	if vm.freeClosure == 0 {
		vm.fault = true
		return 0
	}
	id := vm.freeClosure
	c := &vm.closures[id]
	vm.freeClosure = c.nextFree
	c.inUse = true
	c.gcColor = vm.currentWhite
	c.protoID = pid
	c.numUpv = nUpv
	for i := 0; i < 8; i++ {
		c.upvals[i] = 0
	}
	vm.liveClosures++
	vm.totalAllocs++
	vm.gcDebt += 2
	return id
}

// Find or create an open upvalue pointing to stackIdx (Lua 5.1 luaF_findupval).
func (vm *LuaVM) findUpval(stackIdx int32) int32 {
	var prev int32 = 0
	cur := vm.openUpvals
	for cur > 0 && vm.upvals[cur].stackIdx >= stackIdx {
		if vm.upvals[cur].stackIdx == stackIdx {
			// Ensure surviving color if GC is sweeping
			if vm.upvals[cur].gcColor == vm.sweepDeadWhite && vm.gcState == GCSSweep {
				vm.upvals[cur].gcColor = vm.currentWhite
			}
			return cur
		}
		prev = cur
		cur = vm.upvals[cur].nextOpen
	}

	if vm.freeUpval == 0 {
		vm.gcFullCycle()
	}
	if vm.freeUpval == 0 {
		vm.fault = true
		return 0
	}
	uid := vm.freeUpval
	u := &vm.upvals[uid]
	vm.freeUpval = u.nextFree
	u.inUse = true
	u.gcColor = vm.currentWhite
	u.isOpen = true
	u.stackIdx = stackIdx
	u.closed = nilVal()
	u.nextOpen = cur
	if prev == 0 {
		vm.openUpvals = uid
	} else {
		vm.upvals[prev].nextOpen = uid
	}
	vm.liveUpvals++
	vm.totalAllocs++
	vm.gcDebt += 1
	return uid
}

// Close all open upvalues with stackIdx >= level (Lua 5.1 luaF_close).
func (vm *LuaVM) closeUpvals(level int32) {
	for vm.openUpvals > 0 && vm.upvals[vm.openUpvals].stackIdx >= level {
		uid := vm.openUpvals
		u := &vm.upvals[uid]
		vm.openUpvals = u.nextOpen
		u.closed = vm.stack[u.stackIdx]
		u.isOpen = false
		u.nextOpen = 0
		vm.upvalsClosed++
		// If GC is marking and upvalue was already black, mark the newly closed value!
		if vm.gcState == GCSPropagate && u.gcColor == GCBlack {
			vm.markValue(u.closed)
		}
	}
}

func (vm *LuaVM) getUpvalVal(uid int32) Value {
	u := &vm.upvals[uid]
	if u.isOpen {
		return vm.stack[u.stackIdx]
	}
	return u.closed
}

func (vm *LuaVM) setUpvalVal(uid int32, v Value) {
	u := &vm.upvals[uid]
	if u.isOpen {
		vm.stack[u.stackIdx] = v
	} else {
		u.closed = v
		if vm.gcState == GCSPropagate && u.gcColor == GCBlack {
			vm.markValue(v)
		}
	}
}

// Synchronous helper to invoke a metamethod closure with 1..3 args and return 1 value.
func (vm *LuaVM) callTM(fn Value, arg1, arg2, arg3 Value, nArgs int32) Value {
	if fn.tag != TClosure {
		return nilVal()
	}
	vm.metamethods++
	savedDepth := vm.ciCount
	savedTop := vm.stackTop
	callSlot := savedTop
	vm.stack[callSlot] = fn
	if nArgs >= 1 {
		vm.stack[callSlot+1] = arg1
	}
	if nArgs >= 2 {
		vm.stack[callSlot+2] = arg2
	}
	if nArgs >= 3 {
		vm.stack[callSlot+3] = arg3
	}
	vm.stackTop = callSlot + 1 + nArgs
	if !vm.pushCall(callSlot, nArgs, 1) {
		vm.stackTop = savedTop
		return nilVal()
	}
	vm.runLoop(savedDepth)
	res := vm.stack[callSlot]
	vm.stackTop = savedTop
	return res
}

func (vm *LuaVM) getTableVal(obj, key Value) Value {
	cur := obj
	for depth := 0; depth < 16; depth++ {
		if cur.tag == TTable {
			v := vm.rawGet(cur.ref, key)
			if v.tag != TNil {
				return v
			}
			tm := vm.getTM(cur.ref, vm.tmIndex)
			if tm.tag == TNil {
				return nilVal()
			}
			if tm.tag == TClosure {
				return vm.callTM(tm, cur, key, nilVal(), 2)
			}
			// Table delegation chain (__index is another table!)
			vm.metamethods++
			cur = tm
		} else {
			return nilVal()
		}
	}
	return nilVal()
}

func (vm *LuaVM) setTableVal(obj, key, val Value) {
	cur := obj
	for depth := 0; depth < 16; depth++ {
		if cur.tag == TTable {
			old := vm.rawGet(cur.ref, key)
			if old.tag != TNil {
				vm.rawSet(cur.ref, key, val)
				return
			}
			tm := vm.getTM(cur.ref, vm.tmNewIndex)
			if tm.tag == TNil {
				vm.rawSet(cur.ref, key, val)
				return
			}
			if tm.tag == TClosure {
				_ = vm.callTM(tm, cur, key, val, 3)
				return
			}
			vm.metamethods++
			cur = tm
		} else {
			return
		}
	}
}

func (vm *LuaVM) execBuiltin(bid int8, funcIdx, nArgs, nRes int32) {
	var r0 Value = nilVal()
	switch bid {
	case BUILTIN_SETMETATABLE:
		if nArgs >= 2 && vm.stack[funcIdx+1].tag == TTable {
			tid := vm.stack[funcIdx+1].ref
			mt := vm.stack[funcIdx+2]
			if mt.tag == TTable {
				vm.tables[tid].metatable = mt.ref
				vm.gcBarrierBack(tid)
			} else {
				vm.tables[tid].metatable = 0
			}
			r0 = vm.stack[funcIdx+1]
		}
	case BUILTIN_GETMETATABLE:
		if nArgs >= 1 && vm.stack[funcIdx+1].tag == TTable {
			mt := vm.tables[vm.stack[funcIdx+1].ref].metatable
			if mt > 0 {
				r0 = tblVal(mt)
			}
		}
	case BUILTIN_RAWGET:
		if nArgs >= 2 && vm.stack[funcIdx+1].tag == TTable {
			r0 = vm.rawGet(vm.stack[funcIdx+1].ref, vm.stack[funcIdx+2])
		}
	case BUILTIN_RAWSET:
		if nArgs >= 3 && vm.stack[funcIdx+1].tag == TTable {
			vm.rawSet(vm.stack[funcIdx+1].ref, vm.stack[funcIdx+2], vm.stack[funcIdx+3])
			r0 = vm.stack[funcIdx+1]
		}
	}
	if nRes != 0 {
		vm.stack[funcIdx] = r0
		for i := int32(1); i < nRes; i++ {
			vm.stack[funcIdx+i] = nilVal()
		}
	}
}

func (vm *LuaVM) pushCall(funcIdx, nArgs, nRes int32) bool {
	callee := vm.stack[funcIdx]
	// Support __call metamethod on tables!
	if callee.tag == TTable {
		tm := vm.getTM(callee.ref, vm.tmCall)
		if tm.tag != TClosure {
			vm.fault = true
			return false
		}
		vm.metamethods++
		// Shift arguments right by 1 and insert table as first argument (Lua 5.1 semantics!)
		for i := nArgs; i >= 1; i-- {
			vm.stack[funcIdx+i+1] = vm.stack[funcIdx+i]
		}
		vm.stack[funcIdx+1] = callee
		vm.stack[funcIdx] = tm
		nArgs++
		callee = tm
	}
	if callee.tag != TClosure {
		vm.fault = true
		return false
	}
	cl := &vm.closures[callee.ref]
	p := &vm.protos[cl.protoID]
	if p.builtinID != 0 {
		vm.execBuiltin(p.builtinID, funcIdx, nArgs, nRes)
		return true
	}
	if vm.ciCount >= MAX_CALL_DEPTH {
		vm.fault = true
		return false
	}
	base := funcIdx + 1
	// Pad missing params with nil
	for i := nArgs; i < int32(p.numParams); i++ {
		vm.stack[base+i] = nilVal()
	}
	frameTop := base + int32(p.maxStack)
	if frameTop > MAX_STACK_SLOTS {
		vm.fault = true
		return false
	}
	for i := base + nArgs; i < frameTop; i++ {
		vm.stack[i] = nilVal()
	}
	if frameTop > vm.stackTop {
		vm.stackTop = frameTop
	}
	vm.callStack[vm.ciCount] = CallInfo{
		base:      base,
		funcIdx:   funcIdx,
		closureID: callee.ref,
		pc:        0,
		nResults:  nRes,
	}
	vm.ciCount++
	return true
}

func (vm *LuaVM) rkVal(base int32, p *Proto, rk int) Value {
	if isK(rk) {
		return vm.constPool[p.constStart+int32(indexK(rk))]
	}
	return vm.stack[base+int32(rk)]
}

func luaFloor(x float64) float64 {
	bits := math.Float64bits(x)
	exp := int((bits>>52)&0x7ff) - 1023
	if exp >= 52 {
		return x
	}
	sign := bits >> 63
	if exp < 0 {
		if bits<<1 == 0 {
			return x
		}
		if sign != 0 {
			return -1.0
		}
		return 0.0
	}
	fracMask := (uint64(1) << uint(52-exp)) - 1
	if (bits & fracMask) == 0 {
		return x
	}
	trunc := math.Float64frombits(bits &^ fracMask)
	if sign != 0 {
		return trunc - 1.0
	}
	return trunc
}

func luaPow(base, expVal float64) float64 {
	// Extract non-negative small integer exponent via IEEE-754 bits (zero trunc_sat!)
	bits := math.Float64bits(expVal)
	if bits<<1 == 0 {
		return 1.0
	}
	neg := (bits >> 63) != 0
	e := int((bits>>52)&0x7ff) - 1023
	n := 0
	if e >= 0 && e <= 10 {
		frac := bits & ((uint64(1) << 52) - 1)
		n = int((uint64(1) << uint(e)) | (frac >> uint(52-e)))
	}
	res := 1.0
	b := base
	for n > 0 {
		if (n & 1) != 0 {
			res *= b
		}
		b *= b
		n >>= 1
	}
	if neg && res != 0 {
		return 1.0 / res
	}
	return res
}

func (vm *LuaVM) arithBin(tmID int32, a, b Value, op uint32) Value {
	if a.tag == TNumber && b.tag == TNumber {
		switch op {
		case OP_ADD:
			return numVal(a.num + b.num)
		case OP_SUB:
			return numVal(a.num - b.num)
		case OP_MUL:
			return numVal(a.num * b.num)
		case OP_DIV:
			return numVal(a.num / b.num)
		case OP_MOD:
			return numVal(a.num - luaFloor(a.num/b.num)*b.num)
		case OP_POW:
			return numVal(luaPow(a.num, b.num))
		}
	}
	// Metamethod fallback (__add, __sub, __mul)
	var tm Value = nilVal()
	if a.tag == TTable {
		tm = vm.getTM(a.ref, tmID)
	}
	if tm.tag == TNil && b.tag == TTable {
		tm = vm.getTM(b.ref, tmID)
	}
	if tm.tag == TClosure {
		return vm.callTM(tm, a, b, nilVal(), 2)
	}
	vm.fault = true
	return nilVal()
}

func (vm *LuaVM) eqVal(a, b Value) bool {
	if rawEqual(a, b) {
		return true
	}
	if a.tag == TTable && b.tag == TTable {
		tm := vm.getTM(a.ref, vm.tmEq)
		if tm.tag == TNil {
			tm = vm.getTM(b.ref, vm.tmEq)
		}
		if tm.tag == TClosure {
			return !isFalse(vm.callTM(tm, a, b, nilVal(), 2))
		}
	}
	return false
}

func (vm *LuaVM) ltVal(a, b Value) bool {
	if a.tag == TNumber && b.tag == TNumber {
		return a.num < b.num
	}
	if a.tag == TTable && b.tag == TTable {
		tm := vm.getTM(a.ref, vm.tmLt)
		if tm.tag == TClosure {
			return !isFalse(vm.callTM(tm, a, b, nilVal(), 2))
		}
	}
	return false
}

func (vm *LuaVM) runLoop(stopDepth int32) {
	for vm.ciCount > stopDepth && !vm.fault {
		ci := &vm.callStack[vm.ciCount-1]
		cl := &vm.closures[ci.closureID]
		p := &vm.protos[cl.protoID]
		base := ci.base

		ins := vm.codePool[p.codeStart+ci.pc]
		ci.pc++
		vm.instrCount++

		op := getOp(ins)
		a := getA(ins)

		switch op {
		case OP_MOVE:
			vm.stack[base+int32(a)] = vm.stack[base+int32(getB(ins))]

		case OP_LOADK:
			vm.stack[base+int32(a)] = vm.constPool[p.constStart+int32(getBx(ins))]

		case OP_LOADBOOL:
			vm.stack[base+int32(a)] = boolVal(getB(ins) != 0)
			if getC(ins) != 0 {
				ci.pc++
			}

		case OP_LOADNIL:
			b := getB(ins)
			for r := a; r <= b; r++ {
				vm.stack[base+int32(r)] = nilVal()
			}

		case OP_GETUPVAL:
			vm.stack[base+int32(a)] = vm.getUpvalVal(cl.upvals[getB(ins)])

		case OP_SETUPVAL:
			vm.setUpvalVal(cl.upvals[getB(ins)], vm.stack[base+int32(a)])

		case OP_GETGLOBAL:
			key := vm.constPool[p.constStart+int32(getBx(ins))]
			vm.stack[base+int32(a)] = vm.rawGet(vm.globals, key)

		case OP_SETGLOBAL:
			key := vm.constPool[p.constStart+int32(getBx(ins))]
			vm.rawSet(vm.globals, key, vm.stack[base+int32(a)])

		case OP_GETTABLE:
			obj := vm.stack[base+int32(getB(ins))]
			key := vm.rkVal(base, p, getC(ins))
			vm.stack[base+int32(a)] = vm.getTableVal(obj, key)

		case OP_SETTABLE:
			obj := vm.stack[base+int32(a)]
			key := vm.rkVal(base, p, getB(ins))
			val := vm.rkVal(base, p, getC(ins))
			vm.setTableVal(obj, key, val)

		case OP_NEWTABLE:
			tid := vm.allocTable(getB(ins), getC(ins))
			vm.stack[base+int32(a)] = tblVal(tid)

		case OP_SELF:
			obj := vm.stack[base+int32(getB(ins))]
			key := vm.rkVal(base, p, getC(ins))
			vm.stack[base+int32(a)+1] = obj
			vm.stack[base+int32(a)] = vm.getTableVal(obj, key)

		case OP_ADD:
			vm.stack[base+int32(a)] = vm.arithBin(vm.tmAdd, vm.rkVal(base, p, getB(ins)), vm.rkVal(base, p, getC(ins)), OP_ADD)
		case OP_SUB:
			vm.stack[base+int32(a)] = vm.arithBin(vm.tmSub, vm.rkVal(base, p, getB(ins)), vm.rkVal(base, p, getC(ins)), OP_SUB)
		case OP_MUL:
			vm.stack[base+int32(a)] = vm.arithBin(vm.tmMul, vm.rkVal(base, p, getB(ins)), vm.rkVal(base, p, getC(ins)), OP_MUL)
		case OP_DIV:
			vm.stack[base+int32(a)] = vm.arithBin(0, vm.rkVal(base, p, getB(ins)), vm.rkVal(base, p, getC(ins)), OP_DIV)
		case OP_MOD:
			vm.stack[base+int32(a)] = vm.arithBin(0, vm.rkVal(base, p, getB(ins)), vm.rkVal(base, p, getC(ins)), OP_MOD)
		case OP_POW:
			vm.stack[base+int32(a)] = vm.arithBin(0, vm.rkVal(base, p, getB(ins)), vm.rkVal(base, p, getC(ins)), OP_POW)

		case OP_UNM:
			v := vm.stack[base+int32(getB(ins))]
			if v.tag == TNumber {
				vm.stack[base+int32(a)] = numVal(-v.num)
			} else if v.tag == TTable {
				tm := vm.getTM(v.ref, vm.tmUnm)
				if tm.tag == TClosure {
					vm.stack[base+int32(a)] = vm.callTM(tm, v, v, nilVal(), 2)
				}
			}

		case OP_NOT:
			vm.stack[base+int32(a)] = boolVal(isFalse(vm.stack[base+int32(getB(ins))]))

		case OP_LEN:
			v := vm.stack[base+int32(getB(ins))]
			if v.tag == TTable {
				vm.stack[base+int32(a)] = numVal(float64(vm.tableLen(v.ref)))
			} else if v.tag == TString {
				vm.stack[base+int32(a)] = numVal(float64(vm.strings[v.ref].len))
			}

		case OP_CONCAT:
			b := getB(ins)
			c := getC(ins)
			acc := vm.stack[base+int32(b)]
			for r := b + 1; r <= c; r++ {
				nxt := vm.stack[base+int32(r)]
				if acc.tag == TString && nxt.tag == TString {
					acc = strVal(vm.concatStrings(acc.ref, nxt.ref))
				}
			}
			vm.stack[base+int32(a)] = acc

		case OP_JMP:
			ci.pc += int32(getSBx(ins))

		case OP_EQ:
			cond := vm.eqVal(vm.rkVal(base, p, getB(ins)), vm.rkVal(base, p, getC(ins)))
			if cond != (a != 0) {
				ci.pc++
			}

		case OP_LT:
			cond := vm.ltVal(vm.rkVal(base, p, getB(ins)), vm.rkVal(base, p, getC(ins)))
			if cond != (a != 0) {
				ci.pc++
			}

		case OP_LE:
			vb := vm.rkVal(base, p, getB(ins))
			vc := vm.rkVal(base, p, getC(ins))
			cond := false
			if vb.tag == TNumber && vc.tag == TNumber {
				cond = vb.num <= vc.num
			} else {
				cond = !vm.ltVal(vc, vb)
			}
			if cond != (a != 0) {
				ci.pc++
			}

		case OP_TEST:
			if (!isFalse(vm.stack[base+int32(a)])) != (getC(ins) != 0) {
				ci.pc++
			}

		case OP_TESTSET:
			rb := vm.stack[base+int32(getB(ins))]
			if (!isFalse(rb)) != (getC(ins) != 0) {
				ci.pc++
			} else {
				vm.stack[base+int32(a)] = rb
			}

		case OP_CALL:
			b := getB(ins)
			c := getC(ins)
			nArgs := int32(b - 1)
			nRes := int32(c - 1)
			if !vm.pushCall(base+int32(a), nArgs, nRes) {
				return
			}

		case OP_TAILCALL:
			// Authentic Lua 5.1 proper tail-call reuse of current CallInfo frame!
			b := getB(ins)
			nArgs := int32(b - 1)
			vm.closeUpvals(base)
			calleeIdx := base + int32(a)
			callee := vm.stack[calleeIdx]
			if callee.tag != TClosure {
				if !vm.pushCall(calleeIdx, nArgs, ci.nResults) {
					return
				}
				continue
			}
			ncl := &vm.closures[callee.ref]
			np := &vm.protos[ncl.protoID]
			if np.builtinID != 0 {
				vm.execBuiltin(np.builtinID, calleeIdx, nArgs, ci.nResults)
				// Copy results to ci.funcIdx and return
				if ci.nResults > 0 {
					for i := int32(0); i < ci.nResults; i++ {
						vm.stack[ci.funcIdx+i] = vm.stack[calleeIdx+i]
					}
				}
				vm.ciCount--
				continue
			}
			// Reuse current frame slots in-place!
			dst := ci.funcIdx
			vm.stack[dst] = callee
			for i := int32(1); i <= nArgs; i++ {
				vm.stack[dst+i] = vm.stack[calleeIdx+i]
			}
			newBase := dst + 1
			for i := nArgs; i < int32(np.numParams); i++ {
				vm.stack[newBase+i] = nilVal()
			}
			ci.base = newBase
			ci.closureID = callee.ref
			ci.pc = 0

		case OP_RETURN:
			b := getB(ins)
			vm.closeUpvals(base)
			nRet := int32(b - 1)
			if nRet < 0 {
				nRet = 0
			}
			dst := ci.funcIdx
			want := ci.nResults
			if want < 0 {
				want = nRet
			}
			for i := int32(0); i < want; i++ {
				if i < nRet {
					vm.stack[dst+i] = vm.stack[base+int32(a)+i]
				} else {
					vm.stack[dst+i] = nilVal()
				}
			}
			vm.ciCount--
			if vm.ciCount > 0 {
				prevCI := &vm.callStack[vm.ciCount-1]
				prevP := &vm.protos[vm.closures[prevCI.closureID].protoID]
				vm.stackTop = prevCI.base + int32(prevP.maxStack)
			} else {
				vm.stackTop = dst + want
			}

		case OP_FORPREP:
			vm.stack[base+int32(a)].num -= vm.stack[base+int32(a)+2].num
			ci.pc += int32(getSBx(ins))

		case OP_FORLOOP:
			step := vm.stack[base+int32(a)+2].num
			idx := vm.stack[base+int32(a)].num + step
			limit := vm.stack[base+int32(a)+1].num
			if (step > 0 && idx <= limit) || (step <= 0 && idx >= limit) {
				vm.stack[base+int32(a)].num = idx
				vm.stack[base+int32(a)+3] = numVal(idx)
				ci.pc += int32(getSBx(ins))
			}

		case OP_SETLIST:
			tid := vm.stack[base+int32(a)].ref
			n := getB(ins)
			c := getC(ins)
			if c == 0 {
				c = 1
			}
			offset := int32((c - 1) * 50)
			for i := int32(1); i <= int32(n); i++ {
				vm.rawSet(tid, numVal(float64(offset+i)), vm.stack[base+int32(a)+i])
			}

		case OP_CLOSE:
			vm.closeUpvals(base + int32(a))

		case OP_CLOSURE:
			subPID := vm.subProtoPool[p.protoStart+int32(getBx(ins))]
			subP := &vm.protos[subPID]
			nu := int32(subP.numUpvals)
			cid := vm.allocClosure(subPID, nu)
			ncl := &vm.closures[cid]
			// Authentic Lua 5.1 pseudo-instructions following OP_CLOSURE:
			// OP_MOVE captures local register B; OP_GETUPVAL captures parent upvalue B!
			for i := int32(0); i < nu; i++ {
				pseudo := vm.codePool[p.codeStart+ci.pc]
				ci.pc++
				if getOp(pseudo) == OP_MOVE {
					ncl.upvals[i] = vm.findUpval(base + int32(getB(pseudo)))
				} else {
					ncl.upvals[i] = cl.upvals[getB(pseudo)]
				}
			}
			vm.stack[base+int32(a)] = closVal(cid)

		default:
			vm.fault = true
			return
		}
	}
}

func (vm *LuaVM) executeChunk(pid int32) (Value, bool) {
	cid := vm.allocClosure(pid, 0)
	vm.stack[0] = closVal(cid)
	vm.stackTop = 1
	if !vm.pushCall(0, 0, 1) {
		return nilVal(), false
	}
	vm.runLoop(0)
	res := vm.stack[0]
	// Clear stack roots after execution
	for i := int32(0); i < vm.stackTop; i++ {
		vm.stack[i] = nilVal()
	}
	vm.stackTop = 0
	return res, !vm.fault
}
