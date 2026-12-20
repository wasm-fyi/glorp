{.push checks: off.}

import cek
import programs

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc mixStats(h: uint64, st: CekStats): uint64 =
  var acc = fnv64(h, uint64(st.resultVal.a))
  acc = fnv64(acc, st.steps)
  acc = fnv64(acc, uint64(st.contCaptured))
  acc = fnv64(acc, uint64(st.contInvoked))
  acc = fnv64(acc, uint64(st.envAlloc))
  acc = fnv64(acc, uint64(st.contAlloc))
  acc

proc benchmark*(): uint64 {.exportc.} =
  var acc = 14695981039346656037'u64

  # 1. Early-exit product via call/cc: 0 * 100 + 3 muls = 3
  let s1 = evalCek(progEarlyExitProduct(), 100000'u64)
  if not s1.ok or s1.resultVal.kind != vkInt or s1.resultVal.a != 3:
    return 0xDEAD0001'u64
  acc = mixStats(acc, s1)

  # 2. Pure call/cc loop via continuation reinstatement: sum(1..25) = 325
  let s2 = evalCek(progContLoop(), 100000'u64)
  if not s2.ok or s2.resultVal.kind != vkInt or s2.resultVal.a != 325 or s2.contInvoked != 25'u32:
    return 0xDEAD0002'u64
  acc = mixStats(acc, s2)

  # 3. Two-coroutine ping-pong via call/cc: sum_{i=1..12} i^2 = 650
  let s3 = evalCek(progCoroutinePingPong(), 200000'u64)
  if not s3.ok or s3.resultVal.kind != vkInt or s3.resultVal.a != 650 or s3.contInvoked < 20'u32:
    return 0xDEAD0003'u64
  acc = mixStats(acc, s3)

  # 4. Exceptions via call/cc over recursive traversal: 777 + 23 + 55 = 855
  let s4 = evalCek(progExceptionsViaCallCC(), 100000'u64)
  if not s4.ok or s4.resultVal.kind != vkInt or s4.resultVal.a != 855:
    return 0xDEAD0004'u64
  acc = mixStats(acc, s4)

  # 5. Amb backtracking search for Pythagorean triple (5, 12, 13) -> 51213
  let s5 = evalCek(progAmbPythagoras(), 2000000'u64)
  if not s5.ok or s5.resultVal.kind != vkInt or s5.resultVal.a != 51213:
    return 0xDEAD0005'u64
  acc = mixStats(acc, s5)

  # 6. LetRec Ackermann(3,3)=61 and Fib(14)=377 -> 61377
  let s6 = evalCek(progAckAndFib(), 2000000'u64)
  if not s6.ok or s6.resultVal.kind != vkInt or s6.resultVal.a != 61377:
    return 0xDEAD0006'u64
  acc = mixStats(acc, s6)

  acc
