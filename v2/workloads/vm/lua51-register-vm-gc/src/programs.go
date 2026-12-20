package main

// Lua 5.1 Bytecode Builder & Real-World Workload Programs (dumped/undumped via .luac chunks).

type ProtoBuilder struct {
	vm        *LuaVM
	code      [256]uint32
	codeLen   int32
	consts    [64]Value
	constLen  int32
	subProtos [16]int32
	subLen    int32
	numParams uint8
	numUpvals uint8
	maxStack  uint8
}

var gPB ProtoBuilder

func newBuilder(vm *LuaVM, nParams, nUpvals, maxStack uint8) *ProtoBuilder {
	gPB.vm = vm
	gPB.codeLen = 0
	gPB.constLen = 0
	gPB.subLen = 0
	gPB.numParams = nParams
	gPB.numUpvals = nUpvals
	gPB.maxStack = maxStack
	return &gPB
}

func (b *ProtoBuilder) emit(ins uint32) int32 {
	pc := b.codeLen
	b.code[pc] = ins
	b.codeLen++
	return pc
}

func (b *ProtoBuilder) patchJmp(pc int32, target int32) {
	op := getOp(b.code[pc])
	a := getA(b.code[pc])
	// Lua 5.1 relative jump is relative to pc+1
	b.code[pc] = iAsBx(op, a, int(target-(pc+1)))
}

func (b *ProtoBuilder) kNum(x float64) int {
	v := numVal(x)
	for i := int32(0); i < b.constLen; i++ {
		if rawEqual(b.consts[i], v) {
			return int(i)
		}
	}
	idx := b.constLen
	b.consts[idx] = v
	b.constLen++
	return int(idx)
}

func (b *ProtoBuilder) kStr(s string) int {
	v := strVal(b.vm.internString(s))
	for i := int32(0); i < b.constLen; i++ {
		if rawEqual(b.consts[i], v) {
			return int(i)
		}
	}
	idx := b.constLen
	b.consts[idx] = v
	b.constLen++
	return int(idx)
}

func (b *ProtoBuilder) addSub(pid int32) int {
	idx := b.subLen
	b.subProtos[idx] = pid
	b.subLen++
	return int(idx)
}

func (b *ProtoBuilder) build() int32 {
	vm := b.vm
	pid := vm.protoCount
	vm.protoCount++

	cStart := vm.codePos
	for i := int32(0); i < b.codeLen; i++ {
		vm.codePool[cStart+i] = b.code[i]
	}
	vm.codePos += b.codeLen

	kStart := vm.constPos
	for i := int32(0); i < b.constLen; i++ {
		vm.constPool[kStart+i] = b.consts[i]
	}
	vm.constPos += b.constLen

	pStart := vm.subProtoPos
	for i := int32(0); i < b.subLen; i++ {
		vm.subProtoPool[pStart+i] = b.subProtos[i]
	}
	vm.subProtoPos += b.subLen

	vm.protos[pid] = Proto{
		codeStart:  cStart,
		codeLen:    b.codeLen,
		constStart: kStart,
		constLen:   b.constLen,
		protoStart: pStart,
		protoLen:   b.subLen,
		numParams:  b.numParams,
		numUpvals:  b.numUpvals,
		maxStack:   b.maxStack,
	}
	return pid
}

// Program 1: Shared Lexical Upvalues (OP_CLOSURE, OP_GETUPVAL, OP_SETUPVAL, OP_CLOSE, OP_RETURN)
// Equivalent Lua:
//   local function makePair(seed)
//     local acc = seed
//     local function inc(delta) acc = acc + delta; return acc end
//     local function mul(k) acc = acc * k + 3; return acc end
//     local function get() return acc end
//     return { inc = inc, mul = mul, get = get }
//   end
//   local total = 0
//   for r = 1, 40 do
//     local p = makePair(r * 7)
//     for i = 1, 10 do
//       p.inc(i * 3)
//       if i == 5 then p.mul(2) end
//     end
//     total = total + p.get()
//   end
//   return total
func buildUpvalueProgram(vm *LuaVM) int32 {
	// inc(delta): upval[0]=acc
	pInc := newBuilder(vm, 1, 1, 4)
	pInc.emit(iABC(OP_GETUPVAL, 1, 0, 0)) // R1 = acc
	pInc.emit(iABC(OP_ADD, 1, 1, 0))      // R1 = acc + delta
	pInc.emit(iABC(OP_SETUPVAL, 1, 0, 0)) // acc = R1
	pInc.emit(iABC(OP_RETURN, 1, 2, 0))   // return R1
	pidInc := pInc.build()

	// mul(k): upval[0]=acc
	pMul := newBuilder(vm, 1, 1, 4)
	k3 := pMul.kNum(3)
	pMul.emit(iABC(OP_GETUPVAL, 1, 0, 0))
	pMul.emit(iABC(OP_MUL, 1, 1, 0))
	pMul.emit(iABC(OP_ADD, 1, 1, rkK(k3)))
	pMul.emit(iABC(OP_SETUPVAL, 1, 0, 0))
	pMul.emit(iABC(OP_RETURN, 1, 2, 0))
	pidMul := pMul.build()

	// get(): upval[0]=acc
	pGet := newBuilder(vm, 0, 1, 2)
	pGet.emit(iABC(OP_GETUPVAL, 0, 0, 0))
	pGet.emit(iABC(OP_RETURN, 0, 2, 0))
	pidGet := pGet.build()

	// makePair(seed): R0=seed, R1=acc, R2=tbl, R3=tmp
	pMake := newBuilder(vm, 1, 0, 6)
	kInc := pMake.kStr("inc")
	kMul := pMake.kStr("mul")
	kGet := pMake.kStr("get")
	sInc := pMake.addSub(pidInc)
	sMul := pMake.addSub(pidMul)
	sGet := pMake.addSub(pidGet)

	pMake.emit(iABC(OP_MOVE, 1, 0, 0))    // R1 (acc) = R0 (seed)
	pMake.emit(iABC(OP_NEWTABLE, 2, 0, 4))

	pMake.emit(iABx(OP_CLOSURE, 3, sInc))
	pMake.emit(iABC(OP_MOVE, 0, 1, 0))    // capture R1 (acc)
	pMake.emit(iABC(OP_SETTABLE, 2, rkK(kInc), 3))

	pMake.emit(iABx(OP_CLOSURE, 3, sMul))
	pMake.emit(iABC(OP_MOVE, 0, 1, 0))    // capture SAME R1 (acc)!
	pMake.emit(iABC(OP_SETTABLE, 2, rkK(kMul), 3))

	pMake.emit(iABx(OP_CLOSURE, 3, sGet))
	pMake.emit(iABC(OP_MOVE, 0, 1, 0))    // capture SAME R1 (acc)!
	pMake.emit(iABC(OP_SETTABLE, 2, rkK(kGet), 3))

	pMake.emit(iABC(OP_RETURN, 2, 2, 0))  // closes R1 -> all 3 closures share closed upval!
	pidMake := pMake.build()

	// Main chunk for Program 1:
	// R0=makePair, R1=total, R2..R5=outer for (r=1..40), R6=p, R7..R10=inner for (i=1..10), R11..R13=call temps
	pMain := newBuilder(vm, 0, 0, 16)
	sMake := pMain.addSub(pidMake)
	kZero := pMain.kNum(0)
	kOne := pMain.kNum(1)
	kTwo := pMain.kNum(2)
	kThree := pMain.kNum(3)
	kFive := pMain.kNum(5)
	kSeven := pMain.kNum(7)
	kTen := pMain.kNum(10)
	kForty := pMain.kNum(40)
	mInc := pMain.kStr("inc")
	mMul := pMain.kStr("mul")
	mGet := pMain.kStr("get")

	pMain.emit(iABx(OP_CLOSURE, 0, sMake))
	pMain.emit(iABx(OP_LOADK, 1, kZero)) // total = 0

	// for r = 1, 40, 1
	pMain.emit(iABx(OP_LOADK, 2, kOne))
	pMain.emit(iABx(OP_LOADK, 3, kForty))
	pMain.emit(iABx(OP_LOADK, 4, kOne))
	pcFor1 := pMain.emit(iAsBx(OP_FORPREP, 2, 0))

	lOuterBody := pMain.codeLen
	// p = makePair(r * 7)
	pMain.emit(iABC(OP_MOVE, 11, 0, 0))
	pMain.emit(iABC(OP_MUL, 12, 5, rkK(kSeven)))
	pMain.emit(iABC(OP_CALL, 11, 2, 2))
	pMain.emit(iABC(OP_MOVE, 6, 11, 0))

	// for i = 1, 10, 1
	pMain.emit(iABx(OP_LOADK, 7, kOne))
	pMain.emit(iABx(OP_LOADK, 8, kTen))
	pMain.emit(iABx(OP_LOADK, 9, kOne))
	pcFor2 := pMain.emit(iAsBx(OP_FORPREP, 7, 0))

	lInnerBody := pMain.codeLen
	// p.inc(i * 3)
	pMain.emit(iABC(OP_GETTABLE, 11, 6, rkK(mInc)))
	pMain.emit(iABC(OP_MUL, 12, 10, rkK(kThree)))
	pMain.emit(iABC(OP_CALL, 11, 2, 1))

	// if i == 5 then p.mul(2) end
	pMain.emit(iABC(OP_EQ, 1, 10, rkK(kFive)))
	pcSkipMul := pMain.emit(iAsBx(OP_JMP, 0, 0))
	pMain.emit(iABC(OP_GETTABLE, 11, 6, rkK(mMul)))
	pMain.emit(iABx(OP_LOADK, 12, kTwo))
	pMain.emit(iABC(OP_CALL, 11, 2, 1))
	pMain.patchJmp(pcSkipMul, pMain.codeLen)

	pcLoop2 := pMain.codeLen
	pMain.patchJmp(pcFor2, pcLoop2)
	pMain.emit(iAsBx(OP_FORLOOP, 7, int(lInnerBody-(pcLoop2+1))))

	// total = total + p.get()
	pMain.emit(iABC(OP_GETTABLE, 11, 6, rkK(mGet)))
	pMain.emit(iABC(OP_CALL, 11, 1, 2))
	pMain.emit(iABC(OP_ADD, 1, 1, 11))

	pcLoop1 := pMain.codeLen
	pMain.patchJmp(pcFor1, pcLoop1)
	pMain.emit(iAsBx(OP_FORLOOP, 2, int(lOuterBody-(pcLoop1+1))))

	pMain.emit(iABC(OP_RETURN, 1, 2, 0))
	return pMain.build()
}

// Program 2: Metatable OOP Vector3 + Prototype __index Chain + __add / __mul / __unm / __call!
// Drives table allocation, setmetatable, OP_SELF, metamethod calls, and GC backward write barriers.
func buildMetatableProgram(vm *LuaVM) int32 {
	// Helper: newVec(x, y, z) -> setmetatable({x=x, y=y, z=z}, VecMeta) (upval[0]=VecMeta)
	pNewVec := newBuilder(vm, 3, 1, 8)
	kx := pNewVec.kStr("x")
	ky := pNewVec.kStr("y")
	kz := pNewVec.kStr("z")
	kSetMT := pNewVec.kStr("setmetatable")
	pNewVec.emit(iABC(OP_NEWTABLE, 3, 0, 4))
	pNewVec.emit(iABC(OP_SETTABLE, 3, rkK(kx), 0))
	pNewVec.emit(iABC(OP_SETTABLE, 3, rkK(ky), 1))
	pNewVec.emit(iABC(OP_SETTABLE, 3, rkK(kz), 2))
	pNewVec.emit(iABx(OP_GETGLOBAL, 4, kSetMT))
	pNewVec.emit(iABC(OP_MOVE, 5, 3, 0))
	pNewVec.emit(iABC(OP_GETUPVAL, 6, 0, 0))
	pNewVec.emit(iABC(OP_CALL, 4, 3, 2))
	pNewVec.emit(iABC(OP_RETURN, 4, 2, 0))
	pidNewVec := pNewVec.build()

	// __add(a, b) -> newVec(a.x+b.x, a.y+b.y, a.z+b.z) (upval[0]=newVec)
	pAdd := newBuilder(vm, 2, 1, 8)
	ax, ay, az := pAdd.kStr("x"), pAdd.kStr("y"), pAdd.kStr("z")
	pAdd.emit(iABC(OP_GETUPVAL, 2, 0, 0))
	pAdd.emit(iABC(OP_GETTABLE, 3, 0, rkK(ax)))
	pAdd.emit(iABC(OP_GETTABLE, 6, 1, rkK(ax)))
	pAdd.emit(iABC(OP_ADD, 3, 3, 6))
	pAdd.emit(iABC(OP_GETTABLE, 4, 0, rkK(ay)))
	pAdd.emit(iABC(OP_GETTABLE, 6, 1, rkK(ay)))
	pAdd.emit(iABC(OP_ADD, 4, 4, 6))
	pAdd.emit(iABC(OP_GETTABLE, 5, 0, rkK(az)))
	pAdd.emit(iABC(OP_GETTABLE, 6, 1, rkK(az)))
	pAdd.emit(iABC(OP_ADD, 5, 5, 6))
	pAdd.emit(iABC(OP_TAILCALL, 2, 4, 0))
	pAdd.emit(iABC(OP_RETURN, 2, 0, 0))
	pidAdd := pAdd.build()

	// __mul(a, s) -> newVec(a.x*s, a.y*s, a.z*s) (upval[0]=newVec)
	pMul := newBuilder(vm, 2, 1, 8)
	mx, my, mz := pMul.kStr("x"), pMul.kStr("y"), pMul.kStr("z")
	pMul.emit(iABC(OP_GETUPVAL, 2, 0, 0))
	pMul.emit(iABC(OP_GETTABLE, 3, 0, rkK(mx)))
	pMul.emit(iABC(OP_MUL, 3, 3, 1))
	pMul.emit(iABC(OP_GETTABLE, 4, 0, rkK(my)))
	pMul.emit(iABC(OP_MUL, 4, 4, 1))
	pMul.emit(iABC(OP_GETTABLE, 5, 0, rkK(mz)))
	pMul.emit(iABC(OP_MUL, 5, 5, 1))
	pMul.emit(iABC(OP_TAILCALL, 2, 4, 0))
	pMul.emit(iABC(OP_RETURN, 2, 0, 0))
	pidMul := pMul.build()

	// __unm(a, _) -> newVec(-a.x, -a.y, -a.z) (upval[0]=newVec)
	pUnm := newBuilder(vm, 2, 1, 8)
	ux, uy, uz := pUnm.kStr("x"), pUnm.kStr("y"), pUnm.kStr("z")
	pUnm.emit(iABC(OP_GETUPVAL, 2, 0, 0))
	pUnm.emit(iABC(OP_GETTABLE, 3, 0, rkK(ux))); pUnm.emit(iABC(OP_UNM, 3, 3, 0))
	pUnm.emit(iABC(OP_GETTABLE, 4, 0, rkK(uy))); pUnm.emit(iABC(OP_UNM, 4, 4, 0))
	pUnm.emit(iABC(OP_GETTABLE, 5, 0, rkK(uz))); pUnm.emit(iABC(OP_UNM, 5, 5, 0))
	pUnm.emit(iABC(OP_TAILCALL, 2, 4, 0))
	pUnm.emit(iABC(OP_RETURN, 2, 0, 0))
	pidUnm := pUnm.build()

	// __call(self, other) -> dot(self, other) = self.x*other.x + self.y*other.y + self.z*other.z
	pDot := newBuilder(vm, 2, 0, 6)
	dx, dy, dz := pDot.kStr("x"), pDot.kStr("y"), pDot.kStr("z")
	pDot.emit(iABC(OP_GETTABLE, 2, 0, rkK(dx)))
	pDot.emit(iABC(OP_GETTABLE, 3, 1, rkK(dx)))
	pDot.emit(iABC(OP_MUL, 2, 2, 3))
	pDot.emit(iABC(OP_GETTABLE, 3, 0, rkK(dy)))
	pDot.emit(iABC(OP_GETTABLE, 4, 1, rkK(dy)))
	pDot.emit(iABC(OP_MUL, 3, 3, 4))
	pDot.emit(iABC(OP_ADD, 2, 2, 3))
	pDot.emit(iABC(OP_GETTABLE, 3, 0, rkK(dz)))
	pDot.emit(iABC(OP_GETTABLE, 4, 1, rkK(dz)))
	pDot.emit(iABC(OP_MUL, 3, 3, 4))
	pDot.emit(iABC(OP_ADD, 2, 2, 3))
	pDot.emit(iABC(OP_RETURN, 2, 2, 0))
	pidDot := pDot.build()

	// VecProto.mag2(self) -> self(self) (invokes __call!)
	pMag2 := newBuilder(vm, 1, 0, 4)
	pMag2.emit(iABC(OP_MOVE, 1, 0, 0))
	pMag2.emit(iABC(OP_MOVE, 2, 0, 0))
	pMag2.emit(iABC(OP_CALL, 1, 2, 2))
	pMag2.emit(iABC(OP_RETURN, 1, 2, 0))
	pidMag2 := pMag2.build()

	// Main chunk for Program 2:
	// R0=VecMeta, R1=VecProto, R2=newVec, R3=acc, R4=v1, R5=v2, R6..R9=for(i=1..120), R10..R15=temps
	pMain := newBuilder(vm, 0, 0, 18)
	sNew := pMain.addSub(pidNewVec)
	sAdd := pMain.addSub(pidAdd)
	sMul := pMain.addSub(pidMul)
	sUnm := pMain.addSub(pidUnm)
	sDot := pMain.addSub(pidDot)
	sMag := pMain.addSub(pidMag2)

	kIdx := pMain.kStr("__index")
	kAdd := pMain.kStr("__add")
	kMul := pMain.kStr("__mul")
	kUnm := pMain.kStr("__unm")
	kCall := pMain.kStr("__call")
	kMag2 := pMain.kStr("mag2")
	kScale := pMain.kStr("scale")
	kZero := pMain.kNum(0)
	kOne := pMain.kNum(1)
	kTwo := pMain.kNum(2)
	kThree := pMain.kNum(3)
	kHalf := pMain.kNum(0.5)
	kN := pMain.kNum(120)

	// R0 = VecMeta = {}
	pMain.emit(iABC(OP_NEWTABLE, 0, 0, 8))
	// R1 = VecProto = { mag2 = pMag2, scale = 0.5 }
	pMain.emit(iABC(OP_NEWTABLE, 1, 0, 4))
	pMain.emit(iABx(OP_CLOSURE, 10, sMag))
	pMain.emit(iABC(OP_SETTABLE, 1, rkK(kMag2), 10))
	pMain.emit(iABC(OP_SETTABLE, 1, rkK(kScale), rkK(kHalf)))

	// R2 = newVec (captures R0 = VecMeta)
	pMain.emit(iABx(OP_CLOSURE, 2, sNew))
	pMain.emit(iABC(OP_MOVE, 0, 0, 0))

	// Populate VecMeta
	pMain.emit(iABC(OP_SETTABLE, 0, rkK(kIdx), 1))
	pMain.emit(iABx(OP_CLOSURE, 10, sAdd)); pMain.emit(iABC(OP_MOVE, 0, 2, 0))
	pMain.emit(iABC(OP_SETTABLE, 0, rkK(kAdd), 10))
	pMain.emit(iABx(OP_CLOSURE, 10, sMul)); pMain.emit(iABC(OP_MOVE, 0, 2, 0))
	pMain.emit(iABC(OP_SETTABLE, 0, rkK(kMul), 10))
	pMain.emit(iABx(OP_CLOSURE, 10, sUnm)); pMain.emit(iABC(OP_MOVE, 0, 2, 0))
	pMain.emit(iABC(OP_SETTABLE, 0, rkK(kUnm), 10))
	pMain.emit(iABx(OP_CLOSURE, 10, sDot))
	pMain.emit(iABC(OP_SETTABLE, 0, rkK(kCall), 10))

	// R3 = acc = 0
	pMain.emit(iABx(OP_LOADK, 3, kZero))

	// for i = 1, 120, 1
	pMain.emit(iABx(OP_LOADK, 6, kOne))
	pMain.emit(iABx(OP_LOADK, 7, kN))
	pMain.emit(iABx(OP_LOADK, 8, kOne))
	pcFor := pMain.emit(iAsBx(OP_FORPREP, 6, 0))

	lBody := pMain.codeLen
	// v1 = newVec(i, i + 1, i * 2)
	pMain.emit(iABC(OP_MOVE, 10, 2, 0))
	pMain.emit(iABC(OP_MOVE, 11, 9, 0))
	pMain.emit(iABC(OP_ADD, 12, 9, rkK(kOne)))
	pMain.emit(iABC(OP_MUL, 13, 9, rkK(kTwo)))
	pMain.emit(iABC(OP_CALL, 10, 4, 2))
	pMain.emit(iABC(OP_MOVE, 4, 10, 0))

	// v2 = newVec(i * 3, 2, i)
	pMain.emit(iABC(OP_MOVE, 10, 2, 0))
	pMain.emit(iABC(OP_MUL, 11, 9, rkK(kThree)))
	pMain.emit(iABx(OP_LOADK, 12, kTwo))
	pMain.emit(iABC(OP_MOVE, 13, 9, 0))
	pMain.emit(iABC(OP_CALL, 10, 4, 2))
	pMain.emit(iABC(OP_MOVE, 5, 10, 0))

	// v3 = (v1 + (-v2)) * v1.scale   (exercises __unm, __add, __index chain, __mul!)
	pMain.emit(iABC(OP_UNM, 10, 5, 0))
	pMain.emit(iABC(OP_ADD, 10, 4, 10))
	pMain.emit(iABC(OP_GETTABLE, 11, 4, rkK(kScale))) // reads VecProto.scale via __index!
	pMain.emit(iABC(OP_MUL, 10, 10, 11))

	// acc = acc + v3:mag2() + v1(v2) (exercises OP_SELF, __index method, __call!)
	pMain.emit(iABC(OP_SELF, 11, 10, rkK(kMag2)))
	pMain.emit(iABC(OP_CALL, 11, 2, 2))
	pMain.emit(iABC(OP_ADD, 3, 3, 11))

	pMain.emit(iABC(OP_MOVE, 11, 4, 0))
	pMain.emit(iABC(OP_MOVE, 12, 5, 0))
	pMain.emit(iABC(OP_CALL, 11, 2, 2))
	pMain.emit(iABC(OP_ADD, 3, 3, 11))

	pcLoop := pMain.codeLen
	pMain.patchJmp(pcFor, pcLoop)
	pMain.emit(iAsBx(OP_FORLOOP, 6, int(lBody-(pcLoop+1))))

	pMain.emit(iABC(OP_RETURN, 3, 2, 0))
	return pMain.build()
}

// Program 3: Recursive Quicksort + Dynamic Array/Hash Table Rehash + #t Length + Hash Chaining Stress
func buildSortAndTableProgram(vm *LuaVM) int32 {
	// qsort(arr, lo, hi): R0=arr, R1=lo, R2=hi; global "qsort" for recursion
	// R3=pivot, R4=i, R5=j, R6..R10=temps
	pQ := newBuilder(vm, 3, 0, 14)
	kQ := pQ.kStr("qsort")
	kOne := pQ.kNum(1)

	// if lo >= hi then return end
	pQ.emit(iABC(OP_LT, 1, 1, 2)) // if lo < hi -> continue, else skip next JMP
	pcRet := pQ.emit(iAsBx(OP_JMP, 0, 0))

	// pivot = arr[hi]; i = lo - 1
	pQ.emit(iABC(OP_GETTABLE, 3, 0, 2))
	pQ.emit(iABC(OP_SUB, 4, 1, rkK(kOne)))

	// for j = lo, hi - 1, 1 (R6=idx, R7=lim, R8=step, R9=j)
	pQ.emit(iABC(OP_MOVE, 6, 1, 0))
	pQ.emit(iABC(OP_SUB, 7, 2, rkK(kOne)))
	pQ.emit(iABx(OP_LOADK, 8, kOne))
	pcFor := pQ.emit(iAsBx(OP_FORPREP, 6, 0))

	lForBody := pQ.codeLen
	// if arr[j] <= pivot then i = i + 1; swap(arr[i], arr[j]) end
	pQ.emit(iABC(OP_GETTABLE, 10, 0, 9))
	pQ.emit(iABC(OP_LE, 1, 10, 3))
	pcNoSwap := pQ.emit(iAsBx(OP_JMP, 0, 0))
	pQ.emit(iABC(OP_ADD, 4, 4, rkK(kOne)))
	pQ.emit(iABC(OP_GETTABLE, 11, 0, 4)) // tmp = arr[i]
	pQ.emit(iABC(OP_SETTABLE, 0, 4, 10)) // arr[i] = arr[j]
	pQ.emit(iABC(OP_SETTABLE, 0, 9, 11)) // arr[j] = tmp
	pQ.patchJmp(pcNoSwap, pQ.codeLen)

	pcForLoop := pQ.codeLen
	pQ.patchJmp(pcFor, pcForLoop)
	pQ.emit(iAsBx(OP_FORLOOP, 6, int(lForBody-(pcForLoop+1))))

	// p = i + 1; swap(arr[p], arr[hi])
	pQ.emit(iABC(OP_ADD, 4, 4, rkK(kOne)))
	pQ.emit(iABC(OP_GETTABLE, 10, 0, 4))
	pQ.emit(iABC(OP_SETTABLE, 0, 4, 3))
	pQ.emit(iABC(OP_SETTABLE, 0, 2, 10))

	// qsort(arr, lo, p - 1)
	pQ.emit(iABx(OP_GETGLOBAL, 6, kQ))
	pQ.emit(iABC(OP_MOVE, 7, 0, 0))
	pQ.emit(iABC(OP_MOVE, 8, 1, 0))
	pQ.emit(iABC(OP_SUB, 9, 4, rkK(kOne)))
	pQ.emit(iABC(OP_CALL, 6, 4, 1))

	// tailcall qsort(arr, p + 1, hi)
	pQ.emit(iABx(OP_GETGLOBAL, 6, kQ))
	pQ.emit(iABC(OP_MOVE, 7, 0, 0))
	pQ.emit(iABC(OP_ADD, 8, 4, rkK(kOne)))
	pQ.emit(iABC(OP_MOVE, 9, 2, 0))
	pQ.emit(iABC(OP_TAILCALL, 6, 4, 0))
	pQ.emit(iABC(OP_RETURN, 6, 0, 0))

	pQ.patchJmp(pcRet, pQ.codeLen)
	pQ.emit(iABC(OP_RETURN, 0, 1, 0))
	pidQ := pQ.build()

	// Main chunk for Program 3:
	// Runs 24 rounds of allocating fresh 48-element tables (starting tiny -> triggers rehashTable!),
	// filling pseudo-random keys, sorting via recursive qsort, verifying #t & computing weighted sum!
	pMain := newBuilder(vm, 0, 0, 18)
	sQ := pMain.addSub(pidQ)
	kQName := pMain.kStr("qsort")
	kZero := pMain.kNum(0)
	kOne2 := pMain.kNum(1)
	kRounds := pMain.kNum(24)
	kN := pMain.kNum(48)
	kMul := pMain.kNum(1103)
	kAdd := pMain.kNum(12345)
	kMod := pMain.kNum(4093)

	// _G.qsort = pQ
	pMain.emit(iABx(OP_CLOSURE, 0, sQ))
	pMain.emit(iABx(OP_SETGLOBAL, 0, kQName))

	// R1 = checksum = 0, R2 = seed = 17
	pMain.emit(iABx(OP_LOADK, 1, kZero))
	pMain.emit(iABx(OP_LOADK, 2, pMain.kNum(17)))

	// for r = 1, 24, 1 (R3..R6)
	pMain.emit(iABx(OP_LOADK, 3, kOne2))
	pMain.emit(iABx(OP_LOADK, 4, kRounds))
	pMain.emit(iABx(OP_LOADK, 5, kOne2))
	pcRFor := pMain.emit(iAsBx(OP_FORPREP, 3, 0))

	lRBody := pMain.codeLen
	// R7 = arr = {} (tiny initial size -> forces multiple array+hash rehashes!)
	pMain.emit(iABC(OP_NEWTABLE, 7, 0, 0))

	// for i = 1, 48, 1 (R8..R11)
	pMain.emit(iABx(OP_LOADK, 8, kOne2))
	pMain.emit(iABx(OP_LOADK, 9, kN))
	pMain.emit(iABx(OP_LOADK, 10, kOne2))
	pcFFor := pMain.emit(iAsBx(OP_FORPREP, 8, 0))

	lFBody := pMain.codeLen
	// seed = (seed * 1103 + 12345) % 4093; arr[i] = seed
	pMain.emit(iABC(OP_MUL, 2, 2, rkK(kMul)))
	pMain.emit(iABC(OP_ADD, 2, 2, rkK(kAdd)))
	pMain.emit(iABC(OP_MOD, 2, 2, rkK(kMod)))
	pMain.emit(iABC(OP_SETTABLE, 7, 11, 2))

	pcFLoop := pMain.codeLen
	pMain.patchJmp(pcFFor, pcFLoop)
	pMain.emit(iAsBx(OP_FORLOOP, 8, int(lFBody-(pcFLoop+1))))

	// qsort(arr, 1, #arr)
	pMain.emit(iABx(OP_GETGLOBAL, 12, kQName))
	pMain.emit(iABC(OP_MOVE, 13, 7, 0))
	pMain.emit(iABx(OP_LOADK, 14, kOne2))
	pMain.emit(iABC(OP_LEN, 15, 7, 0))
	pMain.emit(iABC(OP_CALL, 12, 4, 1))

	// Fold sorted arr[i] * i into checksum
	pMain.emit(iABx(OP_LOADK, 8, kOne2))
	pMain.emit(iABC(OP_LEN, 9, 7, 0))
	pMain.emit(iABx(OP_LOADK, 10, kOne2))
	pcSFor := pMain.emit(iAsBx(OP_FORPREP, 8, 0))

	lSBody := pMain.codeLen
	pMain.emit(iABC(OP_GETTABLE, 12, 7, 11))
	pMain.emit(iABC(OP_MUL, 12, 12, 11))
	pMain.emit(iABC(OP_ADD, 1, 1, 12))

	pcSLoop := pMain.codeLen
	pMain.patchJmp(pcSFor, pcSLoop)
	pMain.emit(iAsBx(OP_FORLOOP, 8, int(lSBody-(pcSLoop+1))))

	pcRLoop := pMain.codeLen
	pMain.patchJmp(pcRFor, pcRLoop)
	pMain.emit(iAsBx(OP_FORLOOP, 3, int(lRBody-(pcRLoop+1))))

	pMain.emit(iABC(OP_RETURN, 1, 2, 0))
	return pMain.build()
}
