package main

// Authentic Lua 5.1 Incremental Tri-Color Mark-and-Sweep GC (lgc.c).
//
// Colors:
//   GCWhite0 (1), GCWhite1 (2): unvisited / potentially dead (flipped each cycle)
//   GCGray   (4): reachable, children not yet scanned (on grayList or grayAgain)
//   GCBlack  (8): reachable, all children scanned (mutations trigger write barrier!)

const (
	GCWhite0 uint8 = 1
	GCWhite1 uint8 = 2
	GCGray   uint8 = 4
	GCBlack  uint8 = 8
)

type GCState uint8

const (
	GCSPause     GCState = 0
	GCSPropagate GCState = 1
	GCSAtomic    GCState = 2
	GCSSweep     GCState = 3
)

type GCObjKind uint8

const (
	GCKindTable   GCObjKind = 1
	GCKindClosure GCObjKind = 2
	GCKindUpval   GCObjKind = 3
)

type GCRef struct {
	kind GCObjKind
	id   int32
}

const (
	MAX_CLOSURES  = 1024
	MAX_UPVALS    = 1024
	MAX_GRAY_LIST = 2048
)

type Upval struct {
	inUse    bool
	gcColor  uint8
	nextFree int32
	isOpen   bool
	stackIdx int32 // valid when isOpen == true
	closed   Value // valid when isOpen == false
	nextOpen int32 // linked list of open upvalues sorted descending by stackIdx
}

type Closure struct {
	inUse    bool
	gcColor  uint8
	nextFree int32
	protoID  int32
	numUpv   int32
	upvals   [8]int32 // upvalue handle IDs
}

func (vm *LuaVM) isWhite(color uint8) bool {
	return (color & (GCWhite0 | GCWhite1)) != 0
}

func (vm *LuaVM) otherWhite() uint8 {
	return vm.currentWhite ^ (GCWhite0 | GCWhite1)
}

func (vm *LuaVM) markValue(v Value) {
	switch v.tag {
	case TTable:
		vm.markTable(v.ref)
	case TClosure:
		vm.markClosure(v.ref)
	}
}

func (vm *LuaVM) markTable(tid int32) {
	if tid <= 0 || tid >= MAX_TABLES || !vm.tables[tid].inUse {
		return
	}
	t := &vm.tables[tid]
	if !vm.isWhite(t.gcColor) {
		return
	}
	t.gcColor = GCGray
	if vm.grayTop < MAX_GRAY_LIST {
		vm.grayList[vm.grayTop] = GCRef{kind: GCKindTable, id: tid}
		vm.grayTop++
	}
}

func (vm *LuaVM) markClosure(cid int32) {
	if cid <= 0 || cid >= MAX_CLOSURES || !vm.closures[cid].inUse {
		return
	}
	c := &vm.closures[cid]
	if !vm.isWhite(c.gcColor) {
		return
	}
	c.gcColor = GCGray
	if vm.grayTop < MAX_GRAY_LIST {
		vm.grayList[vm.grayTop] = GCRef{kind: GCKindClosure, id: cid}
		vm.grayTop++
	}
}

func (vm *LuaVM) markUpval(uid int32) {
	if uid <= 0 || uid >= MAX_UPVALS || !vm.upvals[uid].inUse {
		return
	}
	u := &vm.upvals[uid]
	if !vm.isWhite(u.gcColor) {
		return
	}
	u.gcColor = GCGray
	if vm.grayTop < MAX_GRAY_LIST {
		vm.grayList[vm.grayTop] = GCRef{kind: GCKindUpval, id: uid}
		vm.grayTop++
	}
}

// Lua 5.1 backward write barrier for tables (luaC_barrierback):
// If a BLACK table is modified during GCSPropagate, turn it GRAY and schedule on grayAgain!
func (vm *LuaVM) gcBarrierBack(tid int32) {
	if vm.gcState != GCSPropagate {
		return
	}
	t := &vm.tables[tid]
	if t.gcColor == GCBlack {
		t.gcColor = GCGray
		if vm.grayAgainTop < MAX_GRAY_LIST {
			vm.grayAgain[vm.grayAgainTop] = tid
			vm.grayAgainTop++
		}
		vm.gcBarriers++
	}
}

func (vm *LuaVM) gcMarkRoots() {
	vm.grayTop = 0
	vm.grayAgainTop = 0
	// 1. Global environment table
	vm.markTable(vm.globals)
	// 2. Active register stack up to high-water mark
	for i := int32(0); i < vm.stackTop; i++ {
		vm.markValue(vm.stack[i])
	}
	// 3. Active CallInfo closures
	for i := int32(0); i < vm.ciCount; i++ {
		vm.markClosure(vm.callStack[i].closureID)
	}
	// 4. Open upvalues
	u := vm.openUpvals
	for u > 0 {
		vm.markUpval(u)
		u = vm.upvals[u].nextOpen
	}
}

func (vm *LuaVM) gcPropagateOne() bool {
	if vm.grayTop == 0 {
		return false
	}
	vm.grayTop--
	ref := vm.grayList[vm.grayTop]
	switch ref.kind {
	case GCKindTable:
		t := &vm.tables[ref.id]
		if !t.inUse {
			return true
		}
		t.gcColor = GCBlack
		if t.metatable > 0 {
			vm.markTable(t.metatable)
		}
		for i := int32(0); i < t.arrLen; i++ {
			vm.markValue(t.array[i])
		}
		for i := int32(0); i < t.hashSize; i++ {
			if t.nodes[i].key.tag != TNil {
				vm.markValue(t.nodes[i].key)
				vm.markValue(t.nodes[i].val)
			}
		}
	case GCKindClosure:
		c := &vm.closures[ref.id]
		if !c.inUse {
			return true
		}
		c.gcColor = GCBlack
		for i := int32(0); i < c.numUpv; i++ {
			vm.markUpval(c.upvals[i])
		}
	case GCKindUpval:
		u := &vm.upvals[ref.id]
		if !u.inUse {
			return true
		}
		u.gcColor = GCBlack
		if !u.isOpen {
			vm.markValue(u.closed)
		} else {
			vm.markValue(vm.stack[u.stackIdx])
		}
	}
	return true
}

func (vm *LuaVM) gcAtomic() {
	// Re-mark stack & roots atomically + drain grayAgain tables
	for i := int32(0); i < vm.stackTop; i++ {
		vm.markValue(vm.stack[i])
	}
	for i := int32(0); i < vm.ciCount; i++ {
		vm.markClosure(vm.callStack[i].closureID)
	}
	for vm.grayAgainTop > 0 {
		vm.grayAgainTop--
		tid := vm.grayAgain[vm.grayAgainTop]
		if vm.tables[tid].inUse && vm.grayTop < MAX_GRAY_LIST {
			vm.grayList[vm.grayTop] = GCRef{kind: GCKindTable, id: tid}
			vm.grayTop++
		}
	}
	for vm.gcPropagateOne() {
	}

	// Flip white bit so newly allocated objects during sweep survive!
	vm.sweepDeadWhite = vm.currentWhite
	vm.currentWhite = vm.otherWhite()
	vm.sweepPos = 1
	vm.gcState = GCSSweep
}

func (vm *LuaVM) gcSweepBatch(budget int32) {
	dead := vm.sweepDeadWhite
	newWhite := vm.currentWhite
	done := int32(0)

	for vm.sweepPos < MAX_TABLES && done < budget {
		id := vm.sweepPos
		vm.sweepPos++
		done++

		// Sweep table slot id
		if vm.tables[id].inUse {
			if vm.tables[id].gcColor == dead {
				vm.tables[id].inUse = false
				vm.tables[id].nextFree = vm.freeTable
				vm.freeTable = id
				vm.liveTables--
				vm.totalFreed++
			} else {
				vm.tables[id].gcColor = newWhite
			}
		}
		// Sweep closure slot id
		if id < MAX_CLOSURES && vm.closures[id].inUse {
			if vm.closures[id].gcColor == dead {
				vm.closures[id].inUse = false
				vm.closures[id].nextFree = vm.freeClosure
				vm.freeClosure = id
				vm.liveClosures--
				vm.totalFreed++
			} else {
				vm.closures[id].gcColor = newWhite
			}
		}
		// Sweep upvalue slot id
		if id < MAX_UPVALS && vm.upvals[id].inUse {
			if vm.upvals[id].gcColor == dead {
				vm.upvals[id].inUse = false
				vm.upvals[id].nextFree = vm.freeUpval
				vm.freeUpval = id
				vm.liveUpvals--
				vm.totalFreed++
			} else {
				vm.upvals[id].gcColor = newWhite
			}
		}
	}

	if vm.sweepPos >= MAX_TABLES {
		vm.gcState = GCSPause
		vm.gcCycles++
	}
}

// One incremental GC step (called automatically on allocation pressure).
func (vm *LuaVM) gcStep() {
	vm.gcSteps++
	switch vm.gcState {
	case GCSPause:
		vm.gcMarkRoots()
		vm.gcState = GCSPropagate
	case GCSPropagate:
		for i := 0; i < 16; i++ {
			if !vm.gcPropagateOne() {
				vm.gcState = GCSAtomic
				break
			}
		}
	case GCSAtomic:
		vm.gcAtomic()
	case GCSSweep:
		vm.gcSweepBatch(64)
	}
}

func (vm *LuaVM) gcStepCheck() {
	if vm.gcDebt >= 24 {
		vm.gcDebt = 0
		vm.gcStep()
	}
}

func (vm *LuaVM) gcFullCycle() {
	// Finish any in-progress cycle first
	if vm.gcState != GCSPause {
		for vm.gcState != GCSPause {
			vm.gcStep()
		}
	}
	// Run one complete fresh cycle
	vm.gcStep()
	for vm.gcState != GCSPause {
		vm.gcStep()
	}
}
