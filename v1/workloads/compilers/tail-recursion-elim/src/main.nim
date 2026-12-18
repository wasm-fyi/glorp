{.push checks: off.}

import ir, tre

var
  gAst: AstFunc
  gLoop: LoopFunc

proc mix64(h, v: uint64): uint64 {.inline.} =
  var x = h xor v
  x = x * 0x100000001b3'u64
  x = x xor (x shr 33)
  x = x * 0xff51afd7ed558ccd'u64
  x = x xor (x shr 33)
  x

# 1. gcd(a, b) = if b == 0 then a else gcd(b, a mod b)
proc buildGcd(f: var AstFunc) =
  initAstFunc(f, 2)
  let a = eParam(f, 0)
  let b = eParam(f, 1)
  let z = eConst(f, 0)
  let cond = eBin(f, boEq, b, z)
  let recCall = eCall2(f, b, eBin(f, boMod, a, b))
  f.root = eIf(f, cond, a, recCall)

# 2. modpow(base, exp, modv, acc) = if exp <= 0 then acc else if (exp & 1) == 1 then modpow((base*base)%modv, exp>>1, modv, (acc*base)%modv) else modpow((base*base)%modv, exp>>1, modv, acc)
proc buildModPow(f: var AstFunc) =
  initAstFunc(f, 4)
  let base = eParam(f, 0)
  let exp = eParam(f, 1)
  let modv = eParam(f, 2)
  let acc = eParam(f, 3)
  let c0 = eConst(f, 0)
  let c1 = eConst(f, 1)
  let nextBase = eBin(f, boMod, eBin(f, boMul, base, base), modv)
  let nextExp = eBin(f, boShr, exp, c1)
  let nextAcc = eBin(f, boMod, eBin(f, boMul, acc, base), modv)
  let oddCond = eBin(f, boEq, eBin(f, boAnd, exp, c1), c1)
  let oddBranch = eCall4(f, nextBase, nextExp, modv, nextAcc)
  let evenBranch = eCall4(f, nextBase, nextExp, modv, acc)
  f.root = eIf(f, eBin(f, boLe, exp, c0), acc, eIf(f, oddCond, oddBranch, evenBranch))

# 3. sumSq(n) = if n <= 0 then 0 else ((n * n + (n xor 7)) + sumSq(n - 1))  [accumulator intro +]
proc buildSumSq(f: var AstFunc) =
  initAstFunc(f, 1)
  let n = eParam(f, 0)
  let c0 = eConst(f, 0)
  let c1 = eConst(f, 1)
  let c7 = eConst(f, 7)
  let term = eBin(f, boAdd, eBin(f, boMul, n, n), eBin(f, boXor, n, c7))
  let recCall = eCall1(f, eBin(f, boSub, n, c1))
  f.root = eIf(f, eBin(f, boLe, n, c0), c0, eBin(f, boAdd, term, recCall))

# 4. weightedProd(n) = if n <= 1 then 1 else ((n * 3 + 1) * weightedProd(n - 1)) [accumulator intro *]
proc buildWeightedProd(f: var AstFunc) =
  initAstFunc(f, 1)
  let n = eParam(f, 0)
  let c1 = eConst(f, 1)
  let c3 = eConst(f, 3)
  let term = eBin(f, boAdd, eBin(f, boMul, n, c3), c1)
  let recCall = eCall1(f, eBin(f, boSub, n, c1))
  f.root = eIf(f, eBin(f, boLe, n, c1), c1, eBin(f, boMul, term, recCall))

# 5. xorChain(n, s) = if n <= 0 then s else (((n * 0x9e37) + s) xor xorChain(n - 1, s + 3)) [accumulator intro xor]
proc buildXorChain(f: var AstFunc) =
  initAstFunc(f, 2)
  let n = eParam(f, 0)
  let s = eParam(f, 1)
  let c0 = eConst(f, 0)
  let c1 = eConst(f, 1)
  let c3 = eConst(f, 3)
  let cm = eConst(f, 0x9e37'i64)
  let term = eBin(f, boAdd, eBin(f, boMul, n, cm), s)
  let recCall = eCall2(f, eBin(f, boSub, n, c1), eBin(f, boAdd, s, c3))
  f.root = eIf(f, eBin(f, boLe, n, c0), s, eBin(f, boXor, term, recCall))

# 6. collatzSteps(n) = if n <= 1 then 0 else if (n & 1) == 0 then 1 + collatzSteps(n >> 1) else 1 + collatzSteps(3*n + 1)
proc buildCollatz(f: var AstFunc) =
  initAstFunc(f, 1)
  let n = eParam(f, 0)
  let c0 = eConst(f, 0)
  let c1 = eConst(f, 1)
  let c3 = eConst(f, 3)
  let isEven = eBin(f, boEq, eBin(f, boAnd, n, c1), c0)
  let evenStep = eBin(f, boAdd, c1, eCall1(f, eBin(f, boShr, n, c1)))
  let oddStep = eBin(f, boAdd, c1, eCall1(f, eBin(f, boAdd, eBin(f, boMul, c3, n), c1)))
  f.root = eIf(f, eBin(f, boLe, n, c1), c0, eIf(f, isEven, evenStep, oddStep))

proc runTest(p0, p1, p2, p3: int64, expectAcc: bool, digest: var uint64): bool =
  if not eliminateTailRecursion(gAst, gLoop):
    return false
  if gLoop.usesAcc != expectAcc:
    return false

  var initP: array[MAX_PARAMS, int64] = [p0, p1, p2, p3]
  var maxDepth: int32 = 0
  var calls: int32 = 0
  let recRes = evalAstRec(gAst, gAst.root, initP, 0, maxDepth, calls)

  var iters: int32 = 0
  let loopRes = evalLoop(gLoop, initP, iters)

  if recRes != loopRes:
    return false
  if calls > 0 and iters != calls + 1:
    return false

  digest = mix64(digest, cast[uint64](recRes))
  digest = mix64(digest, uint64(maxDepth) or (uint64(iters) shl 16) or (uint64(gLoop.directTailCount) shl 32) or (uint64(gLoop.accTailCount) shl 40))
  true

proc benchmark*(): uint64 {.exportc.} =
  var digest: uint64 = 0xcbf29ce484222325'u64

  buildGcd(gAst)
  for k in 0'i64 ..< 16'i64:
    if not runTest(1071'i64 + k * 97'i64, 462'i64 + k * 31'i64, 0, 0, false, digest):
      return 0xDEAD0001'u64

  buildModPow(gAst)
  for k in 0'i64 ..< 16'i64:
    if not runTest(3'i64 + k * 5'i64, 25'i64 + k * 13'i64, 1000000007'i64, 1'i64, false, digest):
      return 0xDEAD0002'u64

  buildSumSq(gAst)
  for k in 1'i64 .. 16'i64:
    if not runTest(k * 12'i64, 0, 0, 0, true, digest):
      return 0xDEAD0003'u64

  buildWeightedProd(gAst)
  for k in 1'i64 .. 12'i64:
    if not runTest(k + 2'i64, 0, 0, 0, true, digest):
      return 0xDEAD0004'u64

  buildXorChain(gAst)
  for k in 1'i64 .. 16'i64:
    if not runTest(k * 15'i64, k * 7'i64, 0, 0, true, digest):
      return 0xDEAD0005'u64

  buildCollatz(gAst)
  for k in 1'i64 .. 24'i64:
    if not runTest(27'i64 + k * 19'i64, 0, 0, 0, true, digest):
      return 0xDEAD0006'u64

  digest
