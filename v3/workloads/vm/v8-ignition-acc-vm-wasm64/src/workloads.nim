import values
import bytecode

type
  WorkloadFuncs* = object
    fPhysicsMono*: uint32
    fShapeEvalHelper*: uint32
    fPolyShapes*: uint32
    fMegaProtoDict*: uint32
    fAstEval*: uint32
    fAstSuite*: uint32

proc buildAllIgnitionPrograms*(img: var BytecodeImage, wf: var WorkloadFuncs) =
  # ============================================================================
  # Workload 1: Monomorphic Particle Physics Engine
  # Constructs `n` bodies sharing identical hidden-class chain:
  #   Map0 -> x -> y -> vx -> vy -> mass -> drag
  # Then executes 18 physics integration steps warming LoadIC & StoreIC to icMono!
  # Args: r0 = count (48), r1 = seed
  # Locals: r2=arr, r3=i, r4=obj, r5=step, r6=tmp0, r7=tmp1, r8=accSum
  # ============================================================================
  let f1 = img.beginFunc(2, 10)
  wf.fPhysicsMono = f1

  discard img.emit(f1, opCreateArray, imm = 48)
  discard img.emit(f1, opStar, 2) # r2 = arr
  discard img.emit(f1, opLdaZero)
  discard img.emit(f1, opStar, 3) # i = 0

  # Init loop: build 48 monomorphic Body objects (IC slots 0..5)
  let initLoop = img.emit(f1, opLdar, 0)
  discard img.emit(f1, opTestLessThan, 3) # acc = (i < count)
  let initDone = img.emit(f1, opJumpIfFalse, 0)

  discard img.emit(f1, opCreateEmptyObj)
  discard img.emit(f1, opStar, 4) # r4 = obj

  # obj.x = i * 17 + seed
  discard img.emit(f1, opLdar, 3)
  discard img.emit(f1, opMulSmi, imm = 17)
  discard img.emit(f1, opAdd, 1)
  discard img.emit(f1, opStaNamedProperty, 4, PROP_X, 0)

  # obj.y = i * 29 - 100
  discard img.emit(f1, opLdar, 3)
  discard img.emit(f1, opMulSmi, imm = 29)
  discard img.emit(f1, opAddSmi, imm = -100)
  discard img.emit(f1, opStaNamedProperty, 4, PROP_Y, 1)

  # obj.vx = (i % 7) - 3
  discard img.emit(f1, opLdaSmi, imm = 7)
  discard img.emit(f1, opMod, 3)
  discard img.emit(f1, opAddSmi, imm = -3)
  discard img.emit(f1, opStaNamedProperty, 4, PROP_VX, 2)

  # obj.vy = (i % 5) - 2
  discard img.emit(f1, opLdaSmi, imm = 5)
  discard img.emit(f1, opMod, 3)
  discard img.emit(f1, opAddSmi, imm = -2)
  discard img.emit(f1, opStaNamedProperty, 4, PROP_VY, 3)

  # obj.mass = (i % 9) + 2
  discard img.emit(f1, opLdaSmi, imm = 9)
  discard img.emit(f1, opMod, 3)
  discard img.emit(f1, opAddSmi, imm = 2)
  discard img.emit(f1, opStaNamedProperty, 4, PROP_MASS, 4)

  # obj.drag = 1
  discard img.emit(f1, opLdaSmi, imm = 1)
  discard img.emit(f1, opStaNamedProperty, 4, PROP_DRAG, 5)

  # arr[i] = obj
  discard img.emit(f1, opLdar, 4)
  discard img.emit(f1, opStaKeyedProperty, 2, 3)

  discard img.emit(f1, opLdar, 3)
  discard img.emit(f1, opInc)
  discard img.emit(f1, opStar, 3)
  discard img.emit(f1, opJump, initLoop)

  # Simulation loop: 16 ticks over all 48 bodies (IC slots 6..15)
  let simStart = img.emit(f1, opLdaZero)
  img.patchJump(f1, initDone, simStart)
  discard img.emit(f1, opStar, 5) # step = 0
  discard img.emit(f1, opStar, 8) # accSum = 0

  let stepLoop = img.emit(f1, opLdaSmi, imm = 16)
  discard img.emit(f1, opTestLessThan, 5) # step < 16
  let stepDone = img.emit(f1, opJumpIfFalse, 0)

  discard img.emit(f1, opLdaZero)
  discard img.emit(f1, opStar, 3) # i = 0
  let bodyLoop = img.emit(f1, opLdar, 0)
  discard img.emit(f1, opTestLessThan, 3) # i < count
  let bodyDone = img.emit(f1, opJumpIfFalse, 0)

  # r4 = arr[i]
  discard img.emit(f1, opLdar, 3)
  discard img.emit(f1, opLdaKeyedProperty, 2)
  discard img.emit(f1, opStar, 4)

  # obj.x = obj.x + obj.vx
  discard img.emit(f1, opLdaNamedProperty, 4, PROP_X, 6)
  discard img.emit(f1, opStar, 6)
  discard img.emit(f1, opLdaNamedProperty, 4, PROP_VX, 7)
  discard img.emit(f1, opAdd, 6)
  discard img.emit(f1, opStaNamedProperty, 4, PROP_X, 8)

  # obj.y = obj.y + obj.vy
  discard img.emit(f1, opLdaNamedProperty, 4, PROP_Y, 9)
  discard img.emit(f1, opStar, 6)
  discard img.emit(f1, opLdaNamedProperty, 4, PROP_VY, 10)
  discard img.emit(f1, opAdd, 6)
  discard img.emit(f1, opStaNamedProperty, 4, PROP_Y, 11)

  # impulse: vx = vx + drag; vy = vy - drag; accSum += (x ^ y) * mass
  discard img.emit(f1, opLdaNamedProperty, 4, PROP_VX, 12)
  discard img.emit(f1, opStar, 6)
  discard img.emit(f1, opLdaNamedProperty, 4, PROP_DRAG, 13)
  discard img.emit(f1, opAdd, 6)
  discard img.emit(f1, opStaNamedProperty, 4, PROP_VX, 14)

  discard img.emit(f1, opLdaNamedProperty, 4, PROP_X, 15)
  discard img.emit(f1, opStar, 6)
  discard img.emit(f1, opLdaNamedProperty, 4, PROP_Y, 16)
  discard img.emit(f1, opBitXor, 6)
  discard img.emit(f1, opStar, 7)
  discard img.emit(f1, opLdaNamedProperty, 4, PROP_MASS, 17)
  discard img.emit(f1, opMul, 7)
  discard img.emit(f1, opAdd, 8)
  discard img.emit(f1, opStar, 8)

  discard img.emit(f1, opLdar, 3)
  discard img.emit(f1, opInc)
  discard img.emit(f1, opStar, 3)
  discard img.emit(f1, opJump, bodyLoop)

  let nextStep = img.emit(f1, opLdar, 5)
  img.patchJump(f1, bodyDone, nextStep)
  discard img.emit(f1, opInc)
  discard img.emit(f1, opStar, 5)
  discard img.emit(f1, opJump, stepLoop)

  let f1Ret = img.emit(f1, opLdar, 8)
  img.patchJump(f1, stepDone, f1Ret)
  discard img.emit(f1, opReturn)
  img.endFunc(f1)

  # ============================================================================
  # Workload 2: Polymorphic 4-Shape Scene Graph (4-way SIMD128 PIC!)
  # Helper evalShape(r0 = shapeObj):
  #   Reads shared properties `kind`, `x`, `y`, `score` across 4 DISTINCT hidden classes:
  #     Circle   {kind, radius, x, y, score}
  #     Rect     {kind, w, h, x, y, score}
  #     Triangle {kind, base, height, x, y, score}
  #     Capsule  {kind, a, b, radius, x, y, score}
  #   Notice x, y, score are at DIFFERENT slot offsets in each of the 4 hidden classes!
  #   IC slots 20..24 warm to 4-way icPoly and execute via `picProbe4x` / `storeIcProbe4x`!
  # ============================================================================
  let f2h = img.beginFunc(1, 6)
  wf.fShapeEvalHelper = f2h
  # r1 = obj.x (IC 20), r2 = obj.y (IC 21), r3 = obj.kind (IC 22), r4 = obj.score (IC 23)
  discard img.emit(f2h, opLdaNamedProperty, 0, PROP_X, 20)
  discard img.emit(f2h, opStar, 1)
  discard img.emit(f2h, opLdaNamedProperty, 0, PROP_Y, 21)
  discard img.emit(f2h, opStar, 2)
  discard img.emit(f2h, opLdaNamedProperty, 0, PROP_KIND, 22)
  discard img.emit(f2h, opStar, 3)
  discard img.emit(f2h, opLdaNamedProperty, 0, PROP_SCORE, 23)
  discard img.emit(f2h, opStar, 4)

  # newScore = score + (x * 3 + y * 5) ^ (kind * 19)
  discard img.emit(f2h, opLdar, 1)
  discard img.emit(f2h, opMulSmi, imm = 3)
  discard img.emit(f2h, opStar, 5)
  discard img.emit(f2h, opLdar, 2)
  discard img.emit(f2h, opMulSmi, imm = 5)
  discard img.emit(f2h, opAdd, 5)
  discard img.emit(f2h, opStar, 5)
  discard img.emit(f2h, opLdar, 3)
  discard img.emit(f2h, opMulSmi, imm = 19)
  discard img.emit(f2h, opBitXor, 5)
  discard img.emit(f2h, opAdd, 4)
  # Store back via polymorphic StoreIC 24 (in-place update across 4 hidden classes!)
  discard img.emit(f2h, opStaNamedProperty, 0, PROP_SCORE, 24)
  discard img.emit(f2h, opReturn)
  img.endFunc(f2h)

  # Driver fPolyShapes(r0 = count(64), r1 = passes(10))
  # Locals: r2=arr, r3=i, r4=obj, r5=mod4, r6=pass, r7=acc, r8=callArg0
  let f2 = img.beginFunc(2, 10)
  wf.fPolyShapes = f2

  discard img.emit(f2, opCreateArray, imm = 64)
  discard img.emit(f2, opStar, 2)
  discard img.emit(f2, opLdaZero)
  discard img.emit(f2, opStar, 3)

  let bLoop = img.emit(f2, opLdar, 0)
  discard img.emit(f2, opTestLessThan, 3)
  let bDone = img.emit(f2, opJumpIfFalse, 0)

  discard img.emit(f2, opCreateEmptyObj)
  discard img.emit(f2, opStar, 4)
  discard img.emit(f2, opLdaSmi, imm = 3)
  discard img.emit(f2, opBitAnd, 3)
  discard img.emit(f2, opStar, 5) # r5 = i & 3

  # shape.kind = mod4 + 1 (IC 30)
  discard img.emit(f2, opLdar, 5)
  discard img.emit(f2, opInc)
  discard img.emit(f2, opStaNamedProperty, 4, PROP_KIND, 30)

  # Branch on mod4 to attach distinct shape properties -> 4 distinct hidden classes!
  discard img.emit(f2, opLdaZero)
  discard img.emit(f2, opTestEqual, 5)
  let isS0 = img.emit(f2, opJumpIfTrue, 0)
  discard img.emit(f2, opLdaSmi, imm = 1)
  discard img.emit(f2, opTestEqual, 5)
  let isS1 = img.emit(f2, opJumpIfTrue, 0)
  discard img.emit(f2, opLdaSmi, imm = 2)
  discard img.emit(f2, opTestEqual, 5)
  let isS2 = img.emit(f2, opJumpIfTrue, 0)

  # Shape 3 (Capsule): a, b, radius
  discard img.emit(f2, opLdar, 3)
  discard img.emit(f2, opAddSmi, imm = 11)
  discard img.emit(f2, opStaNamedProperty, 4, PROP_A, 31)
  discard img.emit(f2, opLdar, 3)
  discard img.emit(f2, opAddSmi, imm = 23)
  discard img.emit(f2, opStaNamedProperty, 4, PROP_B, 32)
  discard img.emit(f2, opLdar, 3)
  discard img.emit(f2, opAddSmi, imm = 5)
  discard img.emit(f2, opStaNamedProperty, 4, PROP_RADIUS, 33)
  let jCommon0 = img.emit(f2, opJump, 0)

  # Shape 0 (Circle): radius
  let lblS0 = img.emit(f2, opLdar, 3)
  img.patchJump(f2, isS0, lblS0)
  discard img.emit(f2, opAddSmi, imm = 7)
  discard img.emit(f2, opStaNamedProperty, 4, PROP_RADIUS, 34)
  let jCommon1 = img.emit(f2, opJump, 0)

  # Shape 1 (Rect): w, h
  let lblS1 = img.emit(f2, opLdar, 3)
  img.patchJump(f2, isS1, lblS1)
  discard img.emit(f2, opAddSmi, imm = 13)
  discard img.emit(f2, opStaNamedProperty, 4, PROP_W, 35)
  discard img.emit(f2, opLdar, 3)
  discard img.emit(f2, opAddSmi, imm = 17)
  discard img.emit(f2, opStaNamedProperty, 4, PROP_H, 36)
  let jCommon2 = img.emit(f2, opJump, 0)

  # Shape 2 (Triangle): base, height, tag
  let lblS2 = img.emit(f2, opLdar, 3)
  img.patchJump(f2, isS2, lblS2)
  discard img.emit(f2, opAddSmi, imm = 9)
  discard img.emit(f2, opStaNamedProperty, 4, PROP_BASE, 37)
  discard img.emit(f2, opLdar, 3)
  discard img.emit(f2, opAddSmi, imm = 15)
  discard img.emit(f2, opStaNamedProperty, 4, PROP_HEIGHT, 38)
  discard img.emit(f2, opLdaSmi, imm = 99)
  discard img.emit(f2, opStaNamedProperty, 4, PROP_TAG, 39)

  # Common tail properties x, y, score added via polymorphic transition StoreICs 40..42!
  let lblCommon = img.emit(f2, opLdar, 3)
  img.patchJump(f2, jCommon0, lblCommon)
  img.patchJump(f2, jCommon1, lblCommon)
  img.patchJump(f2, jCommon2, lblCommon)
  discard img.emit(f2, opMulSmi, imm = 11)
  discard img.emit(f2, opStaNamedProperty, 4, PROP_X, 40)
  discard img.emit(f2, opLdar, 3)
  discard img.emit(f2, opMulSmi, imm = 7)
  discard img.emit(f2, opStaNamedProperty, 4, PROP_Y, 41)
  discard img.emit(f2, opLdar, 3)
  discard img.emit(f2, opStaNamedProperty, 4, PROP_SCORE, 42)

  # arr[i] = obj (and test SIMD clone on every 8th shape!)
  discard img.emit(f2, opLdar, 4)
  discard img.emit(f2, opStaKeyedProperty, 2, 3)

  discard img.emit(f2, opLdar, 3)
  discard img.emit(f2, opInc)
  discard img.emit(f2, opStar, 3)
  discard img.emit(f2, opJump, bLoop)

  # Run `passes` iterations calling fShapeEvalHelper on every heterogeneous shape
  let evalStart = img.emit(f2, opLdaZero)
  img.patchJump(f2, bDone, evalStart)
  discard img.emit(f2, opStar, 6) # pass = 0
  discard img.emit(f2, opStar, 7) # acc = 0

  let passLoop = img.emit(f2, opLdar, 1)
  discard img.emit(f2, opTestLessThan, 6)
  let passDone = img.emit(f2, opJumpIfFalse, 0)

  discard img.emit(f2, opLdaZero)
  discard img.emit(f2, opStar, 3)
  let itemLoop = img.emit(f2, opLdar, 0)
  discard img.emit(f2, opTestLessThan, 3)
  let itemDone = img.emit(f2, opJumpIfFalse, 0)

  discard img.emit(f2, opLdar, 3)
  discard img.emit(f2, opLdaKeyedProperty, 2)
  discard img.emit(f2, opStar, 8)
  discard img.emit(f2, opCallFunc, f2h, 8, 1)
  discard img.emit(f2, opAdd, 7)
  discard img.emit(f2, opStar, 7)

  discard img.emit(f2, opLdar, 3)
  discard img.emit(f2, opInc)
  discard img.emit(f2, opStar, 3)
  discard img.emit(f2, opJump, itemLoop)

  let nextPass = img.emit(f2, opLdar, 6)
  img.patchJump(f2, itemDone, nextPass)
  discard img.emit(f2, opInc)
  discard img.emit(f2, opStar, 6)
  discard img.emit(f2, opJump, passLoop)

  let f2Ret = img.emit(f2, opLdar, 7)
  img.patchJump(f2, passDone, f2Ret)
  discard img.emit(f2, opReturn)
  img.endFunc(f2)

  # ============================================================================
  # Workload 3: Megamorphic 6-Shape Events, Prototype Inheritance & Delete-to-Dict
  # Args: r0 = count (36)
  # Locals: r1=baseProto, r2=derivedProto, r3=i, r4=obj, r5=mod6, r6=acc, r7=cloneObj
  # ============================================================================
  let f3 = img.beginFunc(1, 9)
  wf.fMegaProtoDict = f3

  # baseProto = { proto_scale: 13, proto_bias: 71 }
  discard img.emit(f3, opCreateEmptyObj)
  discard img.emit(f3, opStar, 1)
  discard img.emit(f3, opLdaSmi, imm = 13)
  discard img.emit(f3, opStaNamedProperty, 1, PROP_PROTO_SCALE, 50)
  discard img.emit(f3, opLdaSmi, imm = 71)
  discard img.emit(f3, opStaNamedProperty, 1, PROP_PROTO_BIAS, 51)

  # derivedProto = Object.create(baseProto); derivedProto.tag = 409
  discard img.emit(f3, opCreateObjWithProto, 1)
  discard img.emit(f3, opStar, 2)
  discard img.emit(f3, opLdaSmi, imm = 409)
  discard img.emit(f3, opStaNamedProperty, 2, PROP_TAG, 52)

  discard img.emit(f3, opLdaZero)
  discard img.emit(f3, opStar, 3) # i = 0
  discard img.emit(f3, opStar, 6) # acc = 0

  let mLoop = img.emit(f3, opLdar, 0)
  discard img.emit(f3, opTestLessThan, 3)
  let mDone = img.emit(f3, opJumpIfFalse, 0)

  # obj = Object.create(derivedProto)
  discard img.emit(f3, opCreateObjWithProto, 2)
  discard img.emit(f3, opStar, 4)
  discard img.emit(f3, opLdaSmi, imm = 6)
  discard img.emit(f3, opMod, 3)
  discard img.emit(f3, opStar, 5) # mod6

  # Attach 1 of 6 unique leading properties -> 6 distinct hidden classes -> pushes IC 60 to icMega!
  discard img.emit(f3, opLdaZero)
  discard img.emit(f3, opTestEqual, 5)
  let m0 = img.emit(f3, opJumpIfTrue, 0)
  discard img.emit(f3, opLdaSmi, imm = 1)
  discard img.emit(f3, opTestEqual, 5)
  let m1 = img.emit(f3, opJumpIfTrue, 0)
  discard img.emit(f3, opLdaSmi, imm = 2)
  discard img.emit(f3, opTestEqual, 5)
  let m2 = img.emit(f3, opJumpIfTrue, 0)
  discard img.emit(f3, opLdaSmi, imm = 3)
  discard img.emit(f3, opTestEqual, 5)
  let m3 = img.emit(f3, opJumpIfTrue, 0)
  discard img.emit(f3, opLdaSmi, imm = 4)
  discard img.emit(f3, opTestEqual, 5)
  let m4 = img.emit(f3, opJumpIfTrue, 0)

  discard img.emit(f3, opLdar, 3); discard img.emit(f3, opStaNamedProperty, 4, PROP_F, 53); let mj0 = img.emit(f3, opJump, 0)
  let lm0 = img.emit(f3, opLdar, 3); img.patchJump(f3, m0, lm0); discard img.emit(f3, opStaNamedProperty, 4, PROP_A, 54); let mj1 = img.emit(f3, opJump, 0)
  let lm1 = img.emit(f3, opLdar, 3); img.patchJump(f3, m1, lm1); discard img.emit(f3, opStaNamedProperty, 4, PROP_B, 55); let mj2 = img.emit(f3, opJump, 0)
  let lm2 = img.emit(f3, opLdar, 3); img.patchJump(f3, m2, lm2); discard img.emit(f3, opStaNamedProperty, 4, PROP_C, 56); let mj3 = img.emit(f3, opJump, 0)
  let lm3 = img.emit(f3, opLdar, 3); img.patchJump(f3, m3, lm3); discard img.emit(f3, opStaNamedProperty, 4, PROP_D, 57); let mj4 = img.emit(f3, opJump, 0)
  let lm4 = img.emit(f3, opLdar, 3); img.patchJump(f3, m4, lm4); discard img.emit(f3, opStaNamedProperty, 4, PROP_E, 58)

  let mJoin = img.emit(f3, opLdar, 3)
  img.patchJump(f3, mj0, mJoin); img.patchJump(f3, mj1, mJoin); img.patchJump(f3, mj2, mJoin)
  img.patchJump(f3, mj3, mJoin); img.patchJump(f3, mj4, mJoin)
  discard img.emit(f3, opMulSmi, imm = 19)
  discard img.emit(f3, opAddSmi, imm = 3)
  # Store val via megamorphic StoreIC 60
  discard img.emit(f3, opStaNamedProperty, 4, PROP_VAL, 60)

  # Clone object using SIMD128 slot copy!
  discard img.emit(f3, opCloneObj, 4)
  discard img.emit(f3, opStar, 7)

  # Read own `val` (megamorphic LoadIC 61) + inherited `proto_scale` (IC 62) + `tag` (IC 63)
  discard img.emit(f3, opLdaNamedProperty, 7, PROP_VAL, 61)
  discard img.emit(f3, opStar, 8)
  discard img.emit(f3, opLdaNamedProperty, 7, PROP_PROTO_SCALE, 62)
  discard img.emit(f3, opMul, 8)
  discard img.emit(f3, opStar, 8)
  discard img.emit(f3, opLdaNamedProperty, 7, PROP_TAG, 63)
  discard img.emit(f3, opAdd, 8)
  discard img.emit(f3, opAdd, 6)
  discard img.emit(f3, opStar, 6)

  # On every 6th object, delete PROP_A -> triggers dictionary-mode fallback, then re-read!
  discard img.emit(f3, opLdaZero)
  discard img.emit(f3, opTestEqual, 5)
  let skipDel = img.emit(f3, opJumpIfFalse, 0)
  discard img.emit(f3, opDeleteProperty, 7, PROP_A)
  discard img.emit(f3, opLdaNamedProperty, 7, PROP_VAL, 64)
  discard img.emit(f3, opBitXor, 6)
  discard img.emit(f3, opStar, 6)

  let mNext = img.emit(f3, opLdar, 3)
  img.patchJump(f3, skipDel, mNext)
  discard img.emit(f3, opInc)
  discard img.emit(f3, opStar, 3)
  discard img.emit(f3, opJump, mLoop)

  let f3Ret = img.emit(f3, opLdar, 6)
  img.patchJump(f3, mDone, f3Ret)
  discard img.emit(f3, opReturn)
  img.endFunc(f3)

  # ============================================================================
  # Workload 4: Recursive Ignition AST Expression Evaluator
  # evalAst(r0 = nodeObj):
  #   op == 0: Const -> return node.val
  #   op == 1: Add   -> return evalAst(node.left) + evalAst(node.right)
  #   op == 2: Sub   -> return evalAst(node.left) - evalAst(node.right)
  #   op == 3: Mul   -> return evalAst(node.left) * evalAst(node.right)
  # ============================================================================
  let f4e = img.beginFunc(1, 6)
  wf.fAstEval = f4e

  discard img.emit(f4e, opLdaNamedProperty, 0, PROP_OP, 70)
  discard img.emit(f4e, opStar, 1) # r1 = op
  discard img.emit(f4e, opLdaZero)
  discard img.emit(f4e, opTestEqual, 1)
  let isConst = img.emit(f4e, opJumpIfTrue, 0)

  # Binary node: r2 = eval(node.left), r3 = eval(node.right)
  discard img.emit(f4e, opLdaNamedProperty, 0, PROP_LEFT, 71)
  discard img.emit(f4e, opStar, 4)
  discard img.emit(f4e, opCallFunc, f4e, 4, 1)
  discard img.emit(f4e, opStar, 2)

  discard img.emit(f4e, opLdaNamedProperty, 0, PROP_RIGHT, 72)
  discard img.emit(f4e, opStar, 4)
  discard img.emit(f4e, opCallFunc, f4e, 4, 1)
  discard img.emit(f4e, opStar, 3)

  discard img.emit(f4e, opLdaSmi, imm = 1)
  discard img.emit(f4e, opTestEqual, 1)
  let isAdd = img.emit(f4e, opJumpIfTrue, 0)
  discard img.emit(f4e, opLdaSmi, imm = 2)
  discard img.emit(f4e, opTestEqual, 1)
  let isSub = img.emit(f4e, opJumpIfTrue, 0)

  # Mul
  discard img.emit(f4e, opLdar, 3)
  discard img.emit(f4e, opMul, 2)
  discard img.emit(f4e, opReturn)

  let lAdd = img.emit(f4e, opLdar, 3)
  img.patchJump(f4e, isAdd, lAdd)
  discard img.emit(f4e, opAdd, 2)
  discard img.emit(f4e, opReturn)

  let lSub = img.emit(f4e, opLdar, 3)
  img.patchJump(f4e, isSub, lSub)
  discard img.emit(f4e, opSub, 2)
  discard img.emit(f4e, opReturn)

  let lConst = img.emit(f4e, opLdaNamedProperty, 0, PROP_VAL, 73)
  img.patchJump(f4e, isConst, lConst)
  discard img.emit(f4e, opReturn)
  img.endFunc(f4e)

  # Driver fAstSuite(r0 = seed): builds a balanced 31-node expression tree in JS objects & evaluates it 8x
  # Locals: r1=nodesArr, r2=i, r3=node, r4=idxTmp, r5=acc, r6=callArg
  let f4 = img.beginFunc(1, 8)
  wf.fAstSuite = f4
  discard img.emit(f4, opCreateArray, imm = 31)
  discard img.emit(f4, opStar, 1)

  # Leaves: indices 15..30 are Const nodes
  discard img.emit(f4, opLdaSmi, imm = 15)
  discard img.emit(f4, opStar, 2)
  let leafL = img.emit(f4, opLdaSmi, imm = 31)
  discard img.emit(f4, opTestLessThan, 2)
  let leafD = img.emit(f4, opJumpIfFalse, 0)

  discard img.emit(f4, opCreateEmptyObj)
  discard img.emit(f4, opStar, 3)
  discard img.emit(f4, opLdaZero)
  discard img.emit(f4, opStaNamedProperty, 3, PROP_OP, 74)
  discard img.emit(f4, opLdar, 2)
  discard img.emit(f4, opAdd, 0)
  discard img.emit(f4, opAddSmi, imm = -12)
  discard img.emit(f4, opStaNamedProperty, 3, PROP_VAL, 75)
  discard img.emit(f4, opLdar, 3)
  discard img.emit(f4, opStaKeyedProperty, 1, 2)

  discard img.emit(f4, opLdar, 2)
  discard img.emit(f4, opInc)
  discard img.emit(f4, opStar, 2)
  discard img.emit(f4, opJump, leafL)

  # Internal nodes: indices 14 down to 0
  let intStart = img.emit(f4, opLdaSmi, imm = 14)
  img.patchJump(f4, leafD, intStart)
  discard img.emit(f4, opStar, 2)

  let intL = img.emit(f4, opLdaZero)
  discard img.emit(f4, opTestLessThan, 2) # i < 0?
  let intD = img.emit(f4, opJumpIfTrue, 0)

  discard img.emit(f4, opCreateEmptyObj)
  discard img.emit(f4, opStar, 3)
  # op = (i % 3) + 1
  discard img.emit(f4, opLdaSmi, imm = 3)
  discard img.emit(f4, opMod, 2)
  discard img.emit(f4, opInc)
  discard img.emit(f4, opStaNamedProperty, 3, PROP_OP, 76)

  # left = nodes[2*i + 1]
  discard img.emit(f4, opLdar, 2)
  discard img.emit(f4, opMulSmi, imm = 2)
  discard img.emit(f4, opInc)
  discard img.emit(f4, opLdaKeyedProperty, 1)
  discard img.emit(f4, opStaNamedProperty, 3, PROP_LEFT, 77)

  # right = nodes[2*i + 2]
  discard img.emit(f4, opLdar, 2)
  discard img.emit(f4, opMulSmi, imm = 2)
  discard img.emit(f4, opAddSmi, imm = 2)
  discard img.emit(f4, opLdaKeyedProperty, 1)
  discard img.emit(f4, opStaNamedProperty, 3, PROP_RIGHT, 78)

  discard img.emit(f4, opLdar, 3)
  discard img.emit(f4, opStaKeyedProperty, 1, 2)

  discard img.emit(f4, opLdar, 2)
  discard img.emit(f4, opDec)
  discard img.emit(f4, opStar, 2)
  discard img.emit(f4, opJump, intL)

  # Evaluate root 6 times to warm recursive ICs
  let evalLStart = img.emit(f4, opLdaZero)
  img.patchJump(f4, intD, evalLStart)
  discard img.emit(f4, opStar, 2) # iter = 0
  discard img.emit(f4, opStar, 5) # acc = 0

  let evLoop = img.emit(f4, opLdaSmi, imm = 6)
  discard img.emit(f4, opTestLessThan, 2)
  let evDone = img.emit(f4, opJumpIfFalse, 0)

  discard img.emit(f4, opLdaZero)
  discard img.emit(f4, opLdaKeyedProperty, 1)
  discard img.emit(f4, opStar, 6)
  discard img.emit(f4, opCallFunc, f4e, 6, 1)
  discard img.emit(f4, opAdd, 5)
  discard img.emit(f4, opStar, 5)

  discard img.emit(f4, opLdar, 2)
  discard img.emit(f4, opInc)
  discard img.emit(f4, opStar, 2)
  discard img.emit(f4, opJump, evLoop)

  let f4Ret = img.emit(f4, opLdar, 5)
  img.patchJump(f4, evDone, f4Ret)
  discard img.emit(f4, opReturn)
  img.endFunc(f4)
