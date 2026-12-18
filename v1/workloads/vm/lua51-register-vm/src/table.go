package main

import "math"

// Authentic Lua 5.1 Hybrid Array + Open-Addressing Hash Table with main-position chaining & Metatables.

const (
	MAX_TABLES      = 1024
	TBL_ARR_CAP     = 64
	TBL_HASH_CAP    = 32 // power of 2
)

type HashNode struct {
	key  Value
	val  Value
	next int32 // index within table's hash [0..hashSize-1], or -1 for end of chain
}

type LuaTable struct {
	inUse     bool
	gcColor   uint8
	nextFree  int32
	metatable int32 // table handle (0 = none)

	arrLen   int32
	array    [TBL_ARR_CAP]Value

	hashSize int32 // 0 or power-of-2 up to TBL_HASH_CAP
	lastFree int32
	nodes    [TBL_HASH_CAP]HashNode
}

func (vm *LuaVM) allocTable(nArray, nHash int) int32 {
	vm.gcStepCheck()
	if vm.freeTable == 0 {
		vm.gcFullCycle()
	}
	if vm.freeTable == 0 {
		vm.fault = true
		return 0
	}
	id := vm.freeTable
	t := &vm.tables[id]
	vm.freeTable = t.nextFree
	t.inUse = true
	t.gcColor = vm.currentWhite
	t.metatable = 0

	if nArray > TBL_ARR_CAP {
		nArray = TBL_ARR_CAP
	}
	t.arrLen = int32(nArray)
	for i := 0; i < TBL_ARR_CAP; i++ {
		t.array[i] = nilVal()
	}

	hsize := int32(4)
	for int(hsize) < nHash && hsize < TBL_HASH_CAP {
		hsize <<= 1
	}
	if hsize > TBL_HASH_CAP {
		hsize = TBL_HASH_CAP
	}
	t.hashSize = hsize
	t.lastFree = hsize
	for i := int32(0); i < hsize; i++ {
		t.nodes[i] = HashNode{key: nilVal(), val: nilVal(), next: -1}
	}

	vm.liveTables++
	vm.totalAllocs++
	vm.gcDebt += 3
	return id
}

func isArrayIntKey(v Value) (int32, bool) {
	if v.tag != TNumber {
		return 0, false
	}
	bits := math.Float64bits(v.num)
	// Must be positive (sign bit 0) and in [1, 64] -> biased exponent in [1023, 1029]
	if (bits >> 63) != 0 {
		return 0, false
	}
	exp := int((bits >> 52) & 0x7ff) - 1023
	if exp < 0 || exp > 6 {
		return 0, false
	}
	frac := bits & ((uint64(1) << 52) - 1)
	shift := uint(52 - exp)
	// Fractional bits below integer bit must be zero
	if (frac & ((uint64(1) << shift) - 1)) != 0 {
		return 0, false
	}
	k := int32((uint64(1) << uint(exp)) | (frac >> shift))
	if k >= 1 && k <= TBL_ARR_CAP {
		return k, true
	}
	return 0, false
}

func (vm *LuaVM) mainPos(t *LuaTable, k Value) int32 {
	h := hashValue(vm, k)
	return int32(h & uint32(t.hashSize-1))
}

func (vm *LuaVM) rawGet(tid int32, key Value) Value {
	if tid <= 0 || tid >= MAX_TABLES || !vm.tables[tid].inUse {
		return nilVal()
	}
	t := &vm.tables[tid]
	if key.tag == TNil {
		return nilVal()
	}
	// 1. Check dense 1-based array part
	if idx, ok := isArrayIntKey(key); ok && idx <= t.arrLen {
		return t.array[idx-1]
	}
	// 2. Probe open-addressing hash chain from main position
	if t.hashSize == 0 {
		return nilVal()
	}
	pos := vm.mainPos(t, key)
	for pos >= 0 {
		n := &t.nodes[pos]
		if rawEqual(n.key, key) {
			return n.val
		}
		pos = n.next
	}
	return nilVal()
}

func (vm *LuaVM) getFreePos(t *LuaTable) int32 {
	for t.lastFree > 0 {
		t.lastFree--
		if t.nodes[t.lastFree].key.tag == TNil {
			return t.lastFree
		}
	}
	return -1
}

// Authentic Lua 5.1 computesizes + rehash (grows array part and/or hash part cleanly).
func (vm *LuaVM) rehashTable(tid int32, extraKey Value) {
	t := &vm.tables[tid]
	var savedKeys [TBL_ARR_CAP + TBL_HASH_CAP]Value
	var savedVals [TBL_ARR_CAP + TBL_HASH_CAP]Value
	count := 0

	for i := int32(0); i < t.arrLen; i++ {
		if t.array[i].tag != TNil {
			savedKeys[count] = numVal(float64(i + 1))
			savedVals[count] = t.array[i]
			count++
		}
	}
	for i := int32(0); i < t.hashSize; i++ {
		if t.nodes[i].key.tag != TNil && t.nodes[i].val.tag != TNil {
			savedKeys[count] = t.nodes[i].key
			savedVals[count] = t.nodes[i].val
			count++
		}
	}

	// Count integer keys in power-of-2 buckets (Lua 5.1 computesizes!)
	var nums [8]int // bucket b holds keys in (2^(b-1), 2^b]
	totalInts := 0
	countInt := func(k Value) {
		if idx, ok := isArrayIntKey(k); ok {
			b := 0
			p := int32(1)
			for p < idx && b < 7 {
				p <<= 1
				b++
			}
			nums[b]++
			totalInts++
		}
	}
	for i := 0; i < count; i++ {
		countInt(savedKeys[i])
	}
	countInt(extraKey)

	// Pick largest power-of-2 array size with >= 50% occupancy
	optimalArr := int32(0)
	na := 0
	accum := 0
	for b := 0; b < 7; b++ {
		accum += nums[b]
		sz := int32(1 << uint(b))
		if sz > TBL_ARR_CAP {
			break
		}
		if accum*2 > int(sz) {
			optimalArr = sz
			na = accum
		}
	}
	if optimalArr < t.arrLen {
		optimalArr = t.arrLen
	}
	if optimalArr > TBL_ARR_CAP {
		optimalArr = TBL_ARR_CAP
	}

	needHash := (count + 1) - na
	if needHash < 4 {
		needHash = 4
	}
	newHSize := int32(4)
	for int(newHSize) < needHash*2 && newHSize < TBL_HASH_CAP {
		newHSize <<= 1
	}

	t.arrLen = optimalArr
	for i := 0; i < TBL_ARR_CAP; i++ {
		t.array[i] = nilVal()
	}
	t.hashSize = newHSize
	t.lastFree = newHSize
	for i := int32(0); i < newHSize; i++ {
		t.nodes[i] = HashNode{key: nilVal(), val: nilVal(), next: -1}
	}

	vm.tableRehashes++
	for i := 0; i < count; i++ {
		vm.rawSetNoBarrier(tid, savedKeys[i], savedVals[i])
	}
}

func (vm *LuaVM) rawSetNoBarrier(tid int32, key, val Value) {
	t := &vm.tables[tid]
	if key.tag == TNil {
		return
	}
	if idx, ok := isArrayIntKey(key); ok && idx <= t.arrLen {
		t.array[idx-1] = val
		return
	}

	// Search existing key in hash chain
	mp := vm.mainPos(t, key)
	pos := mp
	for pos >= 0 {
		if rawEqual(t.nodes[pos].key, key) {
			t.nodes[pos].val = val
			return
		}
		pos = t.nodes[pos].next
	}
	if val.tag == TNil {
		return
	}

	// Insert new key using Lua 5.1 Brent / main-position displacement
	if t.nodes[mp].key.tag == TNil {
		t.nodes[mp] = HashNode{key: key, val: val, next: -1}
		return
	}

	freeIdx := vm.getFreePos(t)
	if freeIdx < 0 {
		vm.rehashTable(tid, key)
		// Retry after rehash
		if idx, ok := isArrayIntKey(key); ok && idx <= t.arrLen {
			t.array[idx-1] = val
			return
		}
		mp = vm.mainPos(t, key)
		if t.nodes[mp].key.tag == TNil {
			t.nodes[mp] = HashNode{key: key, val: val, next: -1}
			return
		}
		freeIdx = vm.getFreePos(t)
		if freeIdx < 0 {
			vm.fault = true
			return
		}
	}

	otherMP := vm.mainPos(t, t.nodes[mp].key)
	if otherMP != mp {
		// Colliding node is NOT at its own main position -> relocate it to freeIdx!
		prev := otherMP
		for prev >= 0 && t.nodes[prev].next != mp {
			prev = t.nodes[prev].next
		}
		if prev >= 0 {
			t.nodes[prev].next = freeIdx
		}
		t.nodes[freeIdx] = t.nodes[mp]
		t.nodes[mp] = HashNode{key: key, val: val, next: -1}
	} else {
		// Colliding node IS at its main position -> chain new node right after mp
		t.nodes[freeIdx] = HashNode{key: key, val: val, next: t.nodes[mp].next}
		t.nodes[mp].next = freeIdx
	}
}

func (vm *LuaVM) rawSet(tid int32, key, val Value) {
	if tid <= 0 || tid >= MAX_TABLES || !vm.tables[tid].inUse {
		return
	}
	vm.rawSetNoBarrier(tid, key, val)
	// Lua 5.1 backward write barrier: mutating a BLACK table with a collectable value reverts it to GRAY!
	if val.tag == TTable || val.tag == TClosure || key.tag == TTable || key.tag == TClosure {
		vm.gcBarrierBack(tid)
	}
}

func (vm *LuaVM) tableLen(tid int32) int32 {
	t := &vm.tables[tid]
	// Binary search on array part (Lua 5.1 luaH_getn)
	j := t.arrLen
	if j > 0 && t.array[j-1].tag == TNil {
		i := int32(0)
		for j-i > 1 {
			m := (i + j) >> 1
			if t.array[m-1].tag == TNil {
				j = m
			} else {
				i = m
			}
		}
		return i
	}
	// Continue into hash part if array part is completely full
	for {
		v := vm.rawGet(tid, numVal(float64(j+1)))
		if v.tag == TNil {
			return j
		}
		j++
	}
}

func (vm *LuaVM) getTM(tid int32, tmStrID int32) Value {
	if tid <= 0 || tid >= MAX_TABLES || !vm.tables[tid].inUse {
		return nilVal()
	}
	mt := vm.tables[tid].metatable
	if mt <= 0 {
		return nilVal()
	}
	return vm.rawGet(mt, strVal(tmStrID))
}
