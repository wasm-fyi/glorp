{.push checks: off.}

import ir
import anf
import cps
import eval

proc fnv1a64U64(h: uint64, v: uint64): uint64 {.inline.} =
  var acc = h
  for s in 0 ..< 8:
    acc = acc xor ((v shr (s * 8)) and 0xff'u64)
    acc *= 1099511628211'u64
  acc

# Nested lets in operator/operand/condition positions (tests ANF associativity & Danvy-Filinski redex elimination)
proc buildNestedLetIf(seed: int64): int32 =
  const
    V_A = 1'i32
    V_B = 2'i32
    V_C = 3'i32
    V_F = 4'i32
    V_X = 5'i32
  # let f = \x -> (let y = x + 3 in y * 2) in
  # let a = (let b = (if (seed < 10) then (seed + 5) else (seed - 2)) in f(b) + 1) in
  # (let c = a * 3 in c + f(a))
  let lamF = sLam(V_X, sLet(6, sPrim(opAdd, sVar(V_X), sLit(3)), sPrim(opMul, sVar(6), sLit(2))))
  let innerIf = sIf(
    sPrim(opLt, sLit(seed), sLit(10)),
    sPrim(opAdd, sLit(seed), sLit(5)),
    sPrim(opSub, sLit(seed), sLit(2))
  )
  let rhsA = sLet(V_B, innerIf, sPrim(opAdd, sApp(sVar(V_F), sVar(V_B)), sLit(1)))
  let body = sLet(V_A, rhsA,
    sLet(V_C, sPrim(opMul, sVar(V_A), sLit(3)),
      sPrim(opAdd, sVar(V_C), sApp(sVar(V_F), sVar(V_A)))))
  sLet(V_F, lamF, body)

# Recursive fib + factorial + higher-order compose
proc buildRecFibAndFact(nFib, nFact: int64): int32 =
  const
    V_FIB = 10'i32
    V_FACT = 11'i32
    V_COMP = 12'i32
    V_N = 13'i32
    V_F = 14'i32
    V_G = 15'i32
    V_X = 16'i32
    V_INC = 17'i32

  let fibBody = sIf(
    sPrim(opLt, sVar(V_N), sLit(2)),
    sVar(V_N),
    sPrim(opAdd,
      sApp(sVar(V_FIB), sPrim(opSub, sVar(V_N), sLit(1))),
      sApp(sVar(V_FIB), sPrim(opSub, sVar(V_N), sLit(2)))))

  let factBody = sIf(
    sPrim(opEq, sVar(V_N), sLit(0)),
    sLit(1),
    sPrim(opMul, sVar(V_N), sApp(sVar(V_FACT), sPrim(opSub, sVar(V_N), sLit(1)))))

  let compLam = sLam(V_F, sLam(V_G, sLam(V_X, sApp(sVar(V_F), sApp(sVar(V_G), sVar(V_X))))))
  let incLam = sLam(V_X, sPrim(opAdd, sVar(V_X), sLit(7)))
  let compCall = sApp(sApp(sApp(sVar(V_COMP), sVar(V_INC)), sVar(V_FIB)), sLit(nFib))

  let expr = sPrim(opAdd, compCall, sApp(sVar(V_FACT), sLit(nFact)))
  sLetRec(V_FIB, V_N, fibBody,
    sLetRec(V_FACT, V_N, factBody,
      sLet(V_COMP, compLam,
        sLet(V_INC, incLam, expr))))

# Non-tail recursion inside arithmetic operands (exercises reifyMK inside MKPrimL/MKPrimR)
proc buildGcdSum(a, b, k: int64): int32 =
  const
    V_SUM = 20'i32
    V_N = 21'i32
  let sumBody = sIf(
    sPrim(opEq, sVar(V_N), sLit(0)),
    sLit(0),
    sPrim(opAdd,
      sPrim(opMul, sVar(V_N), sLit(a)),
      sApp(sVar(V_SUM), sPrim(opSub, sVar(V_N), sLit(1)))))
  let combined = sPrim(opAdd,
    sApp(sVar(V_SUM), sLit(k)),
    sPrim(opMul, sLit(b), sApp(sVar(V_SUM), sLit(k - 2))))
  sLetRec(V_SUM, V_N, sumBody, combined)

proc runProgram(root: int32, checksum: var uint64): bool =
  let anfRoot = convertToAnf(root)
  if not verifyAnf(anfRoot): return false

  let cpsRoot = convertToCpsOnePass(root)
  if not verifyCpsNoAdminRedex(cpsRoot): return false

  resetEval()
  let vSrc = evalSource(root, -1)
  resetEval()
  let vAnf = evalAnf(anfRoot, -1)
  resetEval()
  let vCps = evalCps(cpsRoot, -1)

  if vSrc.kind != vkInt or vAnf.kind != vkInt or vCps.kind != vkInt:
    return false
  if vSrc.i != vAnf.i or vSrc.i != vCps.i:
    return false

  checksum = fnv1a64U64(checksum, cast[uint64](vCps.i))
  checksum = fnv1a64U64(checksum, uint64(gArena.numA))
  checksum = fnv1a64U64(checksum, uint64(gArena.numC))
  true

proc benchmark*(): uint64 {.exportc.} =
  var checksum = 14695981039346656037'u64

  for round in 0'i64 ..< 16'i64:
    resetArena(100)
    let p1 = buildNestedLetIf(round * 3 + 2)
    if not runProgram(p1, checksum): return 0xDEAD0001'u64

    resetArena(100)
    let p2 = buildRecFibAndFact(5 + (round mod 6), 4 + (round mod 5))
    if not runProgram(p2, checksum): return 0xDEAD0002'u64

    resetArena(100)
    let p3 = buildGcdSum(round + 2, (round mod 5) + 1, 6 + (round mod 7))
    if not runProgram(p3, checksum): return 0xDEAD0003'u64

  checksum
