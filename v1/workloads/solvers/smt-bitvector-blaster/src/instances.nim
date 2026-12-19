{.push checks: off.}

import bv_dag

type
  BvProblem* = object
    dag*: BvDag
    root*: int32
    expectedSat*: bool

proc rotl16(d: var BvDag, x: int32, r: int32): int32 =
  let c1 = d.mkConst(16, uint64(r))
  let c2 = d.mkConst(16, uint64(16 - r))
  let hi = d.mkBin(opShl, x, c1)
  let lo = d.mkBin(opLshr, x, c2)
  d.mkBin(opOr, hi, lo)

proc buildBitTwiddlingEquiv(): BvProblem =
  # UNSAT: Clear lowest set bit equivalence: x - (x & -x) != x & (x - 1) on bv32
  var d = initBvDag()
  let x = d.mkVar(32)
  let negX = d.mkUnary(opNeg, x)
  let lsb = d.mkBin(opAnd, x, negX)
  let lhs = d.mkBin(opSub, x, lsb)

  let one = d.mkConst(32, 1)
  let xm1 = d.mkBin(opSub, x, one)
  let rhs = d.mkBin(opAnd, x, xm1)

  let eq = d.mkBin(opEq, lhs, rhs)
  let neq = d.mkUnary(opNot, eq)
  BvProblem(dag: d, root: neq, expectedSat: false)

proc buildWordLevelParityUnsat(): BvProblem =
  # UNSAT solved primarily by word-level rewriter + bit-blaster:
  # ((x * 4 + 2) ^ (y << 2)) & 1 == 1 on bv32 (always even!)
  var d = initBvDag()
  let x = d.mkVar(32)
  let y = d.mkVar(32)
  let c4 = d.mkConst(32, 4)
  let c2 = d.mkConst(32, 2)
  let c1 = d.mkConst(32, 1)
  let t1 = d.mkBin(opAdd, d.mkBin(opMul, x, c4), c2)
  let t2 = d.mkBin(opShl, y, c2)
  let t3 = d.mkBin(opXor, t1, t2)
  let bit0 = d.mkBin(opAnd, t3, c1)
  let eq1 = d.mkBin(opEq, bit0, c1)
  # Also attach a non-trivial redundant constraint so rewriter works through whole DAG
  let z = d.mkVar(32)
  let eqZ = d.mkBin(opEq, d.mkBin(opAdd, z, d.mkConst(32, 10)), d.mkConst(32, 42))
  let root = d.mkBin(opAnd, eq1, eqZ)
  BvProblem(dag: d, root: root, expectedSat: false)

proc buildArxCipherInversion(): BvProblem =
  # SAT: Invert 2-round 16-bit ARX + modular odd-multiply cipher
  # Pick planted secret (x0=0x3A75, y0=0x9C2B) and require solver to recover a valid preimage!
  var d = initBvDag()
  let x = d.mkVar(16)
  let y = d.mkVar(16)

  # Round 1
  let k1 = d.mkConst(16, 0x5A3D'u64)
  let m1 = d.mkConst(16, 0x001D'u64)
  let x1 = d.mkBin(opAdd, d.mkBin(opXor, d.rotl16(x, 3), y), k1)
  let y1 = d.mkBin(opXor, d.rotl16(y, 5), d.mkBin(opMul, x1, m1))

  # Round 2
  let k2 = d.mkConst(16, 0xB7E1'u64)
  let x2 = d.mkBin(opAdd, d.mkBin(opXor, d.rotl16(x1, 7), y1), k2)
  let y2 = d.mkBin(opXor, d.rotl16(y1, 2), x2)

  # Evaluate planted key to get target (tX, tY)
  let planted = @[0x3A75'u64, 0x9C2B'u64]
  let targetX = evalNode(d, x2, planted)
  let targetY = evalNode(d, y2, planted)

  let cX = d.mkBin(opEq, x2, d.mkConst(16, targetX))
  let cY = d.mkBin(opEq, y2, d.mkConst(16, targetY))
  # Add range constraint x < 0x8000 to force unique/tight region
  let cBound = d.mkBin(opUlt, x, d.mkConst(16, 0x8000'u64))
  let root = d.mkBin(opAnd, d.mkBin(opAnd, cX, cY), cBound)
  BvProblem(dag: d, root: root, expectedSat: true)

proc buildMagicDivBy3Equiv(): BvProblem =
  # UNSAT: Prove for all 8-bit unsigned x: ((zext16(x) * 171) >> 9) == q where 3*q + r == x and r < 3
  var d = initBvDag()
  let x = d.mkVar(8)
  let q = d.mkVar(8)
  let r = d.mkVar(8)
  let zero8 = d.mkConst(8, 0)

  let x16 = d.mkConcat(zero8, x)
  let q16 = d.mkConcat(zero8, q)
  let r16 = d.mkConcat(zero8, r)

  let condDiv = d.mkBin(opEq, d.mkBin(opAdd, d.mkBin(opMul, q16, d.mkConst(16, 3)), r16), x16)
  let condRem = d.mkBin(opUlt, r, d.mkConst(8, 3))

  let magic = d.mkBin(opLshr, d.mkBin(opMul, x16, d.mkConst(16, 171)), d.mkConst(16, 9))
  let magic8 = d.mkExtract(magic, 7, 0)
  let neq = d.mkUnary(opNot, d.mkBin(opEq, q, magic8))

  let root = d.mkBin(opAnd, d.mkBin(opAnd, condDiv, condRem), neq)
  BvProblem(dag: d, root: root, expectedSat: false)

proc buildLinearModularSystem(): BvProblem =
  # SAT: 16-bit coupled modular congruence + bitwise + signed comparison + word-level constant prop
  var d = initBvDag()
  let a = d.mkVar(16)
  let b = d.mkVar(16)
  let c = d.mkVar(16)
  let w = d.mkVar(16) # fixed by unit equality (w + 17) == 59 => w == 42

  let cUnit = d.mkBin(opEq, d.mkBin(opAdd, w, d.mkConst(16, 17)), d.mkConst(16, 59))

  # Planted solution: a=137, b=251, c=89, w=42
  let lhs1 = d.mkBin(opAdd, d.mkBin(opMul, a, d.mkConst(16, 5)), d.mkBin(opMul, b, d.mkConst(16, 3)))
  let rhs1 = d.mkBin(opAdd, c, w)
  let e1 = d.mkBin(opEq, d.mkBin(opSub, lhs1, rhs1), d.mkConst(16, (137*5 + 251*3 - 89 - 42) and 0xFFFF))

  let e2 = d.mkBin(opEq, d.mkBin(opXor, d.mkBin(opAdd, a, b), c), d.mkConst(16, ((137 + 251) xor 89)))
  let e3 = d.mkBin(opEq, d.mkBin(opAnd, d.mkBin(opSub, b, a), d.mkConst(16, 0x00FF)), d.mkConst(16, (251 - 137) and 0xFF))
  let boundA = d.mkBin(opUlt, d.mkConst(16, 100), a)
  let boundB = d.mkBin(opSlt, b, d.mkConst(16, 400))
  let boundC = d.mkBin(opUlt, c, d.mkConst(16, 150))

  let r1 = d.mkBin(opAnd, cUnit, e1)
  let r2 = d.mkBin(opAnd, e2, e3)
  let r3 = d.mkBin(opAnd, boundA, d.mkBin(opAnd, boundB, boundC))
  let root = d.mkBin(opAnd, d.mkBin(opAnd, r1, r2), r3)
  BvProblem(dag: d, root: root, expectedSat: true)

proc buildSignedOverflowProperty(): BvProblem =
  # UNSAT: On 12-bit signed arithmetic, if x >= 0 and y >= 0 and x < 1000 and y < 1000,
  # then (x + y) cannot be negative (slt(x+y, 0) is UNSAT since max sum = 1998 < 2048).
  var d = initBvDag()
  let x = d.mkVar(12)
  let y = d.mkVar(12)
  let zero = d.mkConst(12, 0)
  let limit = d.mkConst(12, 1000)

  let xNonNeg = d.mkUnary(opNot, d.mkBin(opSlt, x, zero))
  let yNonNeg = d.mkUnary(opNot, d.mkBin(opSlt, y, zero))
  let xSmall = d.mkBin(opSlt, x, limit)
  let ySmall = d.mkBin(opSlt, y, limit)
  let sumNeg = d.mkBin(opSlt, d.mkBin(opAdd, x, y), zero)

  let c1 = d.mkBin(opAnd, xNonNeg, yNonNeg)
  let c2 = d.mkBin(opAnd, xSmall, ySmall)
  let root = d.mkBin(opAnd, d.mkBin(opAnd, c1, c2), sumNeg)
  BvProblem(dag: d, root: root, expectedSat: false)

proc buildBenchmarkSuite*(): seq[BvProblem] =
  @[
    buildBitTwiddlingEquiv(),
    buildWordLevelParityUnsat(),
    buildArxCipherInversion(),
    buildMagicDivBy3Equiv(),
    buildLinearModularSystem(),
    buildSignedOverflowProperty(),
  ]

{.pop.}
