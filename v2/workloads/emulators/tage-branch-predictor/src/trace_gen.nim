import tage_tables

type
  BranchEvent* = object
    pc*: uint32
    taken*: bool

proc runTraceSuite*(pred: var TagePredictor; seed: uint32): uint64 =
  var rng = seed
  template nextU32(): uint32 =
    rng = rng xor (rng shl 13)
    rng = rng xor (rng shr 17)
    rng = rng xor (rng shl 5)
    rng

  # Phase 1: Nested loop hierarchy (tests short & medium geometric history)
  for outer in 0 ..< 40:
    var i = 0
    while i < 19:
      let takenInner = (i < 18)
      let pr1 = pred.predict(0x00401010'u32)
      pred.update(0x00401010'u32, takenInner, pr1)

      # Correlated parity branch inside loop
      let parity = ((i + outer) and 3) == 0
      let pr2 = pred.predict(0x00401048'u32)
      pred.update(0x00401048'u32, parity, pr2)

      # Dependent branch correlated to parity (long-range correlation)
      let dep = if parity: true else: ((i mod 5) == 0)
      let pr3 = pred.predict(0x0040109C'u32)
      pred.update(0x0040109C'u32, dep, pr3)
      i += 1
    let prOut = pred.predict(0x00401120'u32)
    pred.update(0x00401120'u32, outer < 39, prOut)

  # Phase 2: Long-history correlated producer/consumer chain (64-150 bits separation)
  var ring: array[128, uint8]
  for step in 0 ..< 16000:
    let r = nextU32()
    let prod = ((r and 7'u32) < 3'u32)
    ring[step and 127] = if prod: 1'u8 else: 0'u8
    let pcProd = 0x00402000'u32 + ((uint32(step) and 3'u32) shl 4)
    let prP = pred.predict(pcProd)
    pred.update(pcProd, prod, prP)

    # Filler branches creating geometric separation
    for f in 0 ..< 6:
      let fpc = 0x00403000'u32 + uint32(f * 12)
      let ft = ((step + f) and 1) == 0
      let prF = pred.predict(fpc)
      pred.update(fpc, ft, prF)

    # Consumer correlates with producer from ~100 branches earlier
    let delayed = ring[(step - 16) and 127] == 1'u8
    let consTaken = delayed xor ((step and 7) == 0)
    let prC = pred.predict(0x00404040'u32)
    pred.update(0x00404040'u32, consTaken, prC)

  # Phase 3: State-machine + irregular branches forcing allocations & useful-bit aging
  var state = 0'u32
  for step in 0 ..< 24000:
    let r = nextU32()
    let pc = 0x00405000'u32 + ((state and 15'u32) shl 3)
    let taken = case state and 3'u32
      of 0'u32: (r and 0x1F'u32) < 20'u32
      of 1'u32: ((step mod 7) != 0)
      of 2'u32: ((r xor uint32(step)) and 3'u32) != 0'u32
      else: (state and 4'u32) == 0'u32
    let pr = pred.predict(pc)
    pred.update(pc, taken, pr)
    state = (state * 3'u32 + (if taken: 1'u32 else: 2'u32)) and 31'u32

  # Digest state + stats
  var h = 0xCBF29CE484222325'u64
  template mix(v: uint64) =
    h = h xor v
    h = h * 0x100000001B3'u64

  mix(uint64(pred.stats.branches))
  mix(uint64(pred.stats.mispreds))
  mix(uint64(pred.stats.allocs))
  mix(uint64(pred.stats.altOverrides))
  mix(uint64(pred.stats.agingEvents))
  for i in 0 .. NumTagged:
    mix(uint64(pred.stats.providerHits[i]))

  mix(tage_simd_digest(addr pred.bimodal[0], csize_t(pred.bimodal.len), seed))
  mix(tage_simd_digest(cast[ptr uint8](addr pred.ctrs[0]), csize_t(pred.ctrs.len), seed xor 0x1357'u32))
  mix(tage_simd_digest(cast[ptr uint8](addr pred.tags[0]), csize_t(pred.tags.len * 2), seed xor 0x2468'u32))
  result = h
