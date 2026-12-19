import t800_types, t800_isa

type
  T800Asm* = object
    buf*: array[4096, uint8]
    len*: int32

proc emitByte*(a: var T800Asm, b: uint8) {.inline.} =
  a.buf[a.len] = b
  a.len += 1

proc emitPrefixed*(a: var T800Asm, fn: int32, val: int32) =
  # Emit minimal pfix/nfix prefix chain for any signed 32-bit immediate
  if val >= 0 and val < 16:
    a.emitByte(uint8((fn shl 4) or val))
    return
  if val < 0 and val >= -16:
    # nfix only gives negative high bits: -1 -> nfix 0 -> ~0 shl 4 = 0xFFFFFFF0 | low
    let hi = (not val) shr 4
    let lo = val and 0x0F
    if hi < 16:
      a.emitByte(uint8(0x60 or hi))
      a.emitByte(uint8((fn shl 4) or lo))
      return

  var nibbles: array[8, int32]
  var count = 0
  var v = val
  if v >= 0:
    while v >= 16:
      nibbles[count] = v and 0x0F
      v = v shr 4
      count += 1
    nibbles[count] = v
    for i in countdown(count, 1):
      a.emitByte(uint8(0x20 or nibbles[i]))
    a.emitByte(uint8((fn shl 4) or nibbles[0]))
  else:
    # Negative value: start with nfix on top inverted nibble, then pfix
    var nv = not val
    while nv >= 16:
      nibbles[count] = (val shr (count * 4)) and 0x0F
      nv = nv shr 4
      count += 1
    a.emitByte(uint8(0x60 or (nv and 0x0F)))
    for i in countdown(count - 1, 1):
      a.emitByte(uint8(0x20 or nibbles[i]))
    a.emitByte(uint8((fn shl 4) or (val and 0x0F)))

proc j*(a: var T800Asm, off: int32) = a.emitPrefixed(0, off)
proc ldlp*(a: var T800Asm, idx: int32) = a.emitPrefixed(1, idx)
proc ldnl*(a: var T800Asm, idx: int32) = a.emitPrefixed(3, idx)
proc ldc*(a: var T800Asm, val: int32) = a.emitPrefixed(4, val)
proc ldnlp*(a: var T800Asm, idx: int32) = a.emitPrefixed(5, idx)
proc ldl*(a: var T800Asm, idx: int32) = a.emitPrefixed(7, idx)
proc adc*(a: var T800Asm, val: int32) = a.emitPrefixed(8, val)
proc call*(a: var T800Asm, off: int32) = a.emitPrefixed(9, off)
proc cj*(a: var T800Asm, off: int32) = a.emitPrefixed(10, off)

proc cjTo*(a: var T800Asm, target: int32) =
  # Compute exact relative jump offset accounting for variable pfix/nfix length
  for guessLen in 1 .. 4:
    let off = target - (a.len + int32(guessLen))
    let startLen = a.len
    a.cj(off)
    if a.len - startLen == int32(guessLen):
      return
    a.len = startLen
  a.cj(target - (a.len + 2))
proc ajw*(a: var T800Asm, idx: int32) = a.emitPrefixed(11, idx)
proc eqc*(a: var T800Asm, val: int32) = a.emitPrefixed(12, val)
proc stl*(a: var T800Asm, idx: int32) = a.emitPrefixed(13, idx)
proc stnl*(a: var T800Asm, idx: int32) = a.emitPrefixed(14, idx)
proc opr*(a: var T800Asm, op: int32) = a.emitPrefixed(15, op)

proc installCode*(n: var T800Node, baseAddr: int32, a: T800Asm) =
  for i in 0 ..< a.len:
    writeU8(n, baseAddr + i, a.buf[i])

proc loadTransputerPrograms*(c: var T800Cluster) =
  ## Builds a 4-node T800 ring network:
  ## - Node 0: Spawns 2 internal worker processes (startp/endp) + high-priority ALT aggregator
  ##           that preempts low-priority compute, reads both internal channels via ALT, and
  ##           ships packets out Link 0 to Node 1!
  ## - Node 1: Receives from Link 1 (Node 0), runs FPU transform (fpldnlsn/fpmul/fpadd/fpstnlsn),
  ##           forwards over Link 0 to Node 2.
  ## - Node 2: Receives from Link 1 (Node 1), runs integer hash/transform + 2D sprite prep,
  ##           forwards over Link 0 to Node 3.
  ## - Node 3: Receives from Link 1 (Node 2), executes T800 move2dall + move2dnonzero SIMD blit,
  ##           returns final confirmation over Link 0 to Node 0!

  const
    CODE_BASE = 0x0200'i32
    DATA_IN_BUF = 0x1000'i32
    DATA_OUT_BUF = 0x1800'i32
    SPRITE_SRC = 0x2000'i32
    SPRITE_DST = 0x2400'i32
    CH_W1 = 0x0800'i32
    CH_W2 = 0x0804'i32
    CH_DONE = 0x0808'i32

  # Clear internal channels on all nodes
  for i in 0 ..< NUM_NODES:
    writeI32(c.nodes[i], CH_W1, NOT_PROCESS_P)
    writeI32(c.nodes[i], CH_W2, NOT_PROCESS_P)
    writeI32(c.nodes[i], CH_DONE, NOT_PROCESS_P)

  # Seed sprite & payload data on Node 0 and Node 3
  for y in 0 ..< 16:
    for x in 0 ..< 32:
      let v = uint8(((x * 7 + y * 13) and 0xFF))
      writeU8(c.nodes[0], SPRITE_SRC + int32(y * 32 + x), if ((x + y) and 3) == 0: 0'u8 else: v)
      writeU8(c.nodes[3], SPRITE_SRC + int32(y * 32 + x), if ((x + y) and 3) == 0: 0'u8 else: v)
      writeU8(c.nodes[3], SPRITE_DST + int32(y * 32 + x), uint8(0xAA'u8))

  for k in 0 ..< 32:
    writeF32(c.nodes[0], DATA_IN_BUF + int32(k * 4), float32(k + 1) * 0.5'f32)

  # ---------------- Node 0 Program ----------------
  # Main (Low priority, W=0x4000) spawns Worker1 (Low), Worker2 (Low), and High-Pri ALT Router (pri=0)
  var a0: T800Asm
  # Initialize W[1] = 2 (endp join count) at join workspace 0x4100
  a0.ldc(2)
  a0.ldc(0x4100)
  a0.stnl(1)

  # Build High-priority ALT aggregator process at W=0x4800, Iptr=highAgg
  # First jump over worker & high-pri bodies to main setup
  var mainStart = a0.len
  # Use fixed code offsets:
  # 0x0200: main entry (j to 0x0220)
  # Wait: simpler to put each routine at clean fixed addresses: 0x0200 (main), 0x0400 (w1), 0x0500 (w2), 0x0600 (highAgg)

  # Node 0 Main at 0x0200:
  a0.len = 0
  # Spawn Worker1 (W=0x4200, code=0x0400) via startp? startp takes offset from nextIptr, so let's place main at 0x0200 and use ldpi or exact offset!
  # Actually, let's spawn High-Pri ALT aggregator via runp (so we set its pri=0!)
  # Set W_high[WS_IPTR] = 0x0600, then runp(0x4800 | 0)
  a0.ldc(0x0600)
  a0.ldc(0x4800 - 4)
  a0.stnl(0) # W_high[-1] = 0x0600
  # Also set W_w1[-1] = 0x0400, W_w2[-1] = 0x0500, and spawn both with runp
  a0.ldc(0x0400)
  a0.ldc(0x4200 - 4)
  a0.stnl(0)
  a0.ldc(0x0500)
  a0.ldc(0x4400 - 4)
  a0.stnl(0)
  # Enqueue Worker1 (low), Worker2 (low), HighAgg (high -> preempts immediately!)
  a0.ldc(0x4201) # W=0x4200, pri=1
  a0.opr(0x39)   # runp
  a0.ldc(0x4401) # W=0x4400, pri=1
  a0.opr(0x39)   # runp
  a0.ldc(0x4800) # W=0x4800, pri=0 (High priority! Preempts Node 0 main!)
  a0.opr(0x39)   # runp
  # Wait for completion token on CH_DONE from HighAgg
  a0.ldlp(2)     # C = &W[2] (dst)
  a0.ldc(CH_DONE)# B = chan
  a0.ldc(4)      # A = 4 bytes
  a0.opr(0x07)   # in
  # Also run a move2dnonzero blit on Node 0
  a0.ldc(32)
  a0.stl(0)      # width = 32
  a0.ldc(32)
  a0.stl(1)      # srcStride
  a0.ldc(32)
  a0.stl(2)      # dstStride
  a0.ldc(SPRITE_SRC)
  a0.ldc(SPRITE_DST)
  a0.ldc(16)     # height
  a0.opr(0x5C)   # move2dnonzero
  a0.opr(0xF0)   # halt Node 0
  installCode(c.nodes[0], 0x0200, a0)

  # Node 0 Worker 1 at 0x0400 (sends 8 blocks of 16 bytes on CH_W1, testing low-pri timeslicing)
  var w1: T800Asm
  w1.ldc(8)
  w1.stl(0) # W[0] = counter = 8
  let w1Loop = w1.len
  w1.ldc(DATA_IN_BUF)
  w1.ldc(CH_W1)
  w1.ldc(16)
  w1.opr(0x0B) # out 16 bytes on CH_W1
  w1.ldl(0)
  w1.adc(-1)
  w1.stl(0)
  w1.ldl(0)
  w1.eqc(0)
  w1.cjTo(w1Loop)
  # When counter != 0: eqc(0) produces 0 -> cj jumps! When counter == 0: eqc(0) produces 1 -> falls through!
  w1.opr(0x15) # stopp
  installCode(c.nodes[0], 0x0400, w1)

  # Node 0 Worker 2 at 0x0500 (sends 8 blocks of 16 bytes on CH_W2)
  var w2: T800Asm
  w2.ldc(8)
  w2.stl(0)
  let w2Loop = w2.len
  w2.ldc(DATA_IN_BUF + 64)
  w2.ldc(CH_W2)
  w2.ldc(16)
  w2.opr(0x0B)
  w2.ldl(0)
  w2.adc(-1)
  w2.stl(0)
  w2.ldl(0)
  w2.eqc(0)
  w2.cjTo(w2Loop)
  w2.opr(0x15)
  installCode(c.nodes[0], 0x0500, w2)

  # Node 0 High-Priority ALT Aggregator at 0x0600:
  # Loops 16 times using ALT across CH_W1 and CH_W2, forwards each 16-byte packet over LINK0_OUT to Node 1!
  # Then receives final ack over LINK1_IN from Node 3 and signals CH_DONE.
  var ha: T800Asm
  ha.ldc(16)
  ha.stl(4) # W[4] = 16 messages
  let haLoopStart = ha.len
  ha.opr(0x43) # alt
  ha.ldc(CH_W1)
  ha.ldc(1)
  ha.opr(0x48) # enbc(CH_W1, guard=1)
  ha.ldc(CH_W2)
  ha.ldc(1)
  ha.opr(0x48) # enbc(CH_W2, guard=1)
  ha.opr(0x44) # altwt
  # disc(CH_W1, guard=1, off1) & disc(CH_W2, guard=1, off2)
  # Measure branch offsets cleanly:
  var b1Start, b2Start, afterBranches: int32
  # Placeholder offsets: branch 1 at +0 after altend, branch 2 after branch 1
  ha.ldc(CH_W1)
  ha.ldc(1)
  ha.ldc(0) # offset 0 -> first branch right after altend!
  ha.opr(0x2F) # disc
  # Compute offset to branch 2 dynamically: branch 1 is 10 bytes (ldc DATA_OUT, ldc CH_W1, ldc 16, opr in, j end)
  ha.ldc(CH_W2)
  ha.ldc(1)
  ha.ldc(11) # exact byte length of branch 1 below? Let's verify exact byte count!
  ha.opr(0x2F) # disc
  ha.opr(0x45) # altend
  b1Start = ha.len
  ha.ldc(DATA_OUT_BUF)
  ha.ldc(CH_W1)
  ha.ldc(16)
  ha.opr(0x07) # in 16 bytes from CH_W1
  ha.j(11)     # jump over branch 2 (check exact len below!)
  b2Start = ha.len
  ha.ldc(DATA_OUT_BUF)
  ha.ldc(CH_W2)
  ha.ldc(16)
  ha.opr(0x07) # in 16 bytes from CH_W2
  afterBranches = ha.len
  # Patch exact branch 2 offset and j skip!
  let b1Len = b2Start - b1Start
  let b2Len = afterBranches - b2Start
  # Re-emit ha cleanly with exact b1Len & b2Len!
  ha.len = haLoopStart
  ha.opr(0x43)
  ha.ldc(CH_W1); ha.ldc(1); ha.opr(0x48)
  ha.ldc(CH_W2); ha.ldc(1); ha.opr(0x48)
  ha.opr(0x44)
  ha.ldc(CH_W1); ha.ldc(1); ha.ldc(0); ha.opr(0x2F)
  ha.ldc(CH_W2); ha.ldc(1); ha.ldc(b1Len); ha.opr(0x2F)
  ha.opr(0x45)
  ha.ldc(DATA_OUT_BUF); ha.ldc(CH_W1); ha.ldc(16); ha.opr(0x07)
  ha.j(b2Len)
  ha.ldc(DATA_OUT_BUF); ha.ldc(CH_W2); ha.ldc(16); ha.opr(0x07)
  # Forward 16 bytes over external LINK0_OUT to Node 1
  ha.ldc(DATA_OUT_BUF)
  ha.ldc(LINK0_OUT)
  ha.ldc(16)
  ha.opr(0x0B) # out
  # Loop 16 times
  ha.ldl(4)
  ha.adc(-1)
  ha.stl(4)
  ha.ldl(4)
  ha.eqc(0)
  ha.cjTo(haLoopStart)
  # Wait for final 16-byte result returning on LINK1_IN from Node 3
  ha.ldc(DATA_OUT_BUF + 256)
  ha.ldc(LINK1_IN)
  ha.ldc(16)
  ha.opr(0x07) # in
  # Signal CH_DONE to Node 0 Main
  ha.ldc(1234)
  ha.stl(5)
  ha.ldlp(5)
  ha.ldc(CH_DONE)
  ha.ldc(4)
  ha.opr(0x0B) # out
  ha.opr(0x15) # stopp
  installCode(c.nodes[0], 0x0600, ha)

  # ---------------- Node 1 Program (FPU Pipeline) ----------------
  # Receives 16 packets of 4 float32s from LINK1_IN, computes x * 1.5 + 2.0 via T800 FPU, forwards over LINK0_OUT
  var a1: T800Asm
  writeF32(c.nodes[1], 0x0900, 1.5'f32)
  writeF32(c.nodes[1], 0x0904, 2.0'f32)
  a1.ldc(16)
  a1.stl(0)
  let n1Loop = a1.len
  a1.ldc(DATA_IN_BUF)
  a1.ldc(LINK1_IN)
  a1.ldc(16)
  a1.opr(0x07) # in
  for f in 0 ..< 4:
    a1.ldc(DATA_IN_BUF + int32(f * 4))
    a1.opr(0x8E) # fpldnlsn
    a1.ldc(0x0900)
    a1.opr(0x8E)
    a1.opr(0x89) # fpmul
    a1.ldc(0x0904)
    a1.opr(0x8E)
    a1.opr(0x87) # fpadd
    a1.ldc(DATA_IN_BUF + int32(f * 4))
    a1.opr(0x88) # fpstnlsn
  a1.ldc(DATA_IN_BUF)
  a1.ldc(LINK0_OUT)
  a1.ldc(16)
  a1.opr(0x0B) # out
  a1.ldl(0)
  a1.adc(-1)
  a1.stl(0)
  a1.ldl(0)
  a1.eqc(0)
  a1.cjTo(n1Loop)
  a1.opr(0xF0) # halt Node 1
  installCode(c.nodes[1], 0x0200, a1)

  # ---------------- Node 2 Program (Worker Spawn + Integer Transform) ----------------
  var a2: T800Asm
  a2.ldc(16)
  a2.stl(0)
  let n2Loop = a2.len
  a2.ldc(DATA_IN_BUF)
  a2.ldc(LINK1_IN)
  a2.ldc(16)
  a2.opr(0x07) # in
  for w in 0 ..< 4:
    a2.ldc(DATA_IN_BUF + int32(w * 4))
    a2.ldnl(0)
    a2.ldc(3)
    a2.opr(0x08) # prod
    a2.adc(7)
    a2.ldc(DATA_OUT_BUF + int32(w * 4))
    a2.stnl(0)
  a2.ldc(DATA_OUT_BUF)
  a2.ldc(LINK0_OUT)
  a2.ldc(16)
  a2.opr(0x0B) # out
  a2.ldl(0)
  a2.adc(-1)
  a2.stl(0)
  a2.ldl(0)
  a2.eqc(0)
  a2.cjTo(n2Loop)
  a2.opr(0xF0) # halt Node 2
  installCode(c.nodes[2], 0x0200, a2)

  # ---------------- Node 3 Program (Sink + move2d + Ack back to Node 0) ----------------
  var a3: T800Asm
  a3.ldc(16)
  a3.stl(0)
  let n3Loop = a3.len
  a3.ldc(DATA_IN_BUF)
  a3.ldc(LINK1_IN)
  a3.ldc(16)
  a3.opr(0x07) # in
  # Copy into accumulated output table at DATA_OUT_BUF + W[0]*16? Simpler: move to SPRITE_SRC[0..15] and run move2dall!
  a3.ldc(16)
  a3.stl(4) # width = 16
  a3.ldc(16)
  a3.stl(5) # srcStride
  a3.ldc(16)
  a3.stl(6) # dstStride
  # Actually move2dall reads W[0], W[1], W[2], so store params in W[0..2] and loop counter in W[3]!
  # Rewrite a3 with W[3] as loop counter so W[0..2] hold move2d params!
  a3.len = 0
  a3.ldc(16)
  a3.stl(3) # W[3] = 16
  let n3Loop2 = a3.len
  a3.ldc(DATA_IN_BUF)
  a3.ldc(LINK1_IN)
  a3.ldc(16)
  a3.opr(0x07)
  a3.ldc(16); a3.stl(0)
  a3.ldc(16); a3.stl(1)
  a3.ldc(16); a3.stl(2)
  a3.ldc(DATA_IN_BUF)
  a3.ldc(DATA_OUT_BUF)
  a3.ldc(1)
  a3.opr(0x5B) # move2dall
  a3.ldl(3)
  a3.adc(-1)
  a3.stl(3)
  a3.ldl(3)
  a3.eqc(0)
  a3.cjTo(n3Loop2)
  # Also perform move2dnonzero sprite composition on Node 3
  a3.ldc(32); a3.stl(0)
  a3.ldc(32); a3.stl(1)
  a3.ldc(32); a3.stl(2)
  a3.ldc(SPRITE_SRC)
  a3.ldc(SPRITE_DST)
  a3.ldc(16)
  a3.opr(0x5C) # move2dnonzero
  # Send final 16-byte result back over LINK0_OUT to Node 0
  a3.ldc(DATA_OUT_BUF)
  a3.ldc(LINK0_OUT)
  a3.ldc(16)
  a3.opr(0x0B)
  a3.opr(0xF0) # halt Node 3
  installCode(c.nodes[3], 0x0200, a3)

  # Boot all 4 nodes at Iptr = 0x0200, Wptr = 0x4000, Low priority (pri=1)
  for i in 0 ..< NUM_NODES:
    c.nodes[i].wptr = 0x4000
    c.nodes[i].iptr = 0x0200
    c.nodes[i].pri = 1
    c.nodes[i].idle = false
    c.nodes[i].halted = false
