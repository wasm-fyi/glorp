# Algebraic-Effect Coroutines & Delimited Effect Handlers in Nim

type
  CoroStepFn* = proc(env: pointer, pc: int32): int32 {.cdecl.}

  EffectEnvHeader* = object
    yieldCount*: int32
    raiseCount*: int32
    abortCount*: int32
    reserved*: int32

  GenPipelineEnv* = object
    hdr*: EffectEnvHeader
    curVal*: int32
    limit*: int32
    sum*: int64
    fibA*: int32
    fibB*: int32
    primeCand*: int32

  BacktrackEnv* = object
    hdr*: EffectEnvHeader
    n*: int32
    solutions*: int32
    pruned*: int32
    cols*: array[16, int32]
    diag1*: uint32
    diag2*: uint32
    colMask*: uint32
    solHash*: uint64

  TransducerEnv* = object
    hdr*: EffectEnvHeader
    ring*: array[64, int32]
    idx*: int32
    state*: int32
    accum*: int64

proc eff_throw_yield*(val: int32, next_pc: int32) {.importc, cdecl.}
proc eff_throw_raise*(code: int32, payload: int32) {.importc, cdecl.}
proc eff_throw_abort*(code: int32) {.importc, cdecl.}
proc eff_run_coro*(fn: CoroStepFn, env: pointer, start_pc: int32, max_steps: int32): uint64 {.importc, cdecl.}

proc eff_try_probe*(fn: CoroStepFn, env: pointer, depth: int32): uint64 {.importc, cdecl.}

# 1. Generator Coroutine: interleaved Collatz + Fibonacci + Prime-sieve stream with Yield/Raise/Abort
proc generatorCoroStep*(rawEnv: pointer, pc: int32): int32 {.cdecl.} =
  let env = cast[ptr GenPipelineEnv](rawEnv)
  case pc
  of 0:
    # Step 0: advance Collatz & yield even/odd parity steps
    if env.curVal <= 1:
      env.curVal = env.limit + 17
      env.limit += 7
      if env.limit > 260:
        eff_throw_abort(777)
      eff_throw_raise(42, 1) # raise state-reset effect resuming at pc=1
    if (env.curVal and 1) == 0:
      env.curVal = env.curVal shr 1
    else:
      env.curVal = env.curVal * 3 + 1
    env.sum += int64(env.curVal)
    eff_throw_yield(env.curVal, 1)
  of 1:
    # Step 1: Fibonacci modular generator
    let nxt = (env.fibA + env.fibB) mod 1000003'i32
    env.fibA = env.fibB
    env.fibB = nxt
    env.sum += int64(nxt)
    if (nxt and 31) == 0:
      eff_throw_raise(128, 2) # raise high-code effect -> resume pc=2
    eff_throw_yield(nxt, 2)
  of 2:
    # Step 2: Trial-division prime candidate filter
    var p = env.primeCand
    var isPrime = p >= 2
    var d = 2'i32
    while d * d <= p:
      if (p mod d) == 0:
        isPrime = false
        break
      d += 1
    env.primeCand += 1
    if isPrime:
      env.sum += int64(p * 13)
      eff_throw_yield(p, 0)
    else:
      return 0 # direct tail-call transition without yielding
  else:
    return -1
  return -1

# 2. Non-Deterministic N-Queens Backtracking via `eff_try_probe` (try_table) & `eff_throw_raise`
proc queensProbe*(rawEnv: pointer, row: int32): int32 {.cdecl.}

proc queensProbe*(rawEnv: pointer, row: int32): int32 {.cdecl.} =
  let env = cast[ptr BacktrackEnv](rawEnv)
  if row == env.n:
    env.solutions += 1
    var h = env.solHash
    for i in 0 ..< env.n:
      h = (h xor uint64(env.cols[i] + 1)) * 1099511628211'u64
    env.solHash = h
    return 1

  var foundAny = false
  for c in 0'i32 ..< env.n:
    let cBit = 1'u32 shl c
    let d1Bit = 1'u32 shl (row + c)
    let d2Bit = 1'u32 shl (row - c + env.n)
    if ((env.colMask and cBit) != 0'u32) or
       ((env.diag1 and d1Bit) != 0'u32) or
       ((env.diag2 and d2Bit) != 0'u32):
      env.pruned += 1
      continue

    env.cols[row] = c
    env.colMask = env.colMask or cBit
    env.diag1 = env.diag1 or d1Bit
    env.diag2 = env.diag2 or d2Bit

    let pr = eff_try_probe(queensProbe, rawEnv, row + 1)
    if (pr and 0xffffffff'u64) == 0'u64:
      foundAny = true

    env.colMask = env.colMask and (not cBit)
    env.diag1 = env.diag1 and (not d1Bit)
    env.diag2 = env.diag2 and (not d2Bit)

  if not foundAny:
    # Backtrack via Wasm 3.0 try_table exception effect!
    env.hdr.raiseCount += 1
    eff_throw_raise(10 + row, row)
  return 1

# 3. Stateful Ring-Buffer Transducer Coroutine
proc transducerStep*(rawEnv: pointer, pc: int32): int32 {.cdecl.} =
  let env = cast[ptr TransducerEnv](rawEnv)
  if env.idx >= 256:
    eff_throw_abort(9001)
  let slot = env.idx and 63
  let x = env.ring[slot]
  env.idx += 1
  if (x and 7) == 0:
    env.state = (env.state * 33 + x) and 0x7fffffff'i32
    eff_throw_raise(55, (pc + 1) and 1)
  elif (x and 1) == 1:
    env.accum += int64(x * 7 - env.state)
    eff_throw_yield(x, 0)
  else:
    env.accum += int64(x xor env.state)
    return 1
  return 0
