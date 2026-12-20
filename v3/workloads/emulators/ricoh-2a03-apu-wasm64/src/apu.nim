const
  LENGTH_TABLE*: array[32, uint8] = [
    10'u8, 254, 20,  2, 40,  4, 80,  6,
    160,   8, 60, 10, 14, 12, 26, 14,
    12,   16, 24, 18, 48, 20, 96, 22,
    192,  24, 72, 26, 16, 28, 32, 30
  ]

  DUTY_TABLE*: array[4, array[8, uint8]] = [
    [0'u8, 1, 0, 0, 0, 0, 0, 0],
    [0'u8, 1, 1, 0, 0, 0, 0, 0],
    [0'u8, 1, 1, 1, 1, 0, 0, 0],
    [1'u8, 0, 0, 1, 1, 1, 1, 1]
  ]

  TRIANGLE_SEQ*: array[32, uint8] = [
    15'u8, 14, 13, 12, 11, 10, 9, 8, 7, 6, 5, 4, 3, 2, 1, 0,
    0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15
  ]

  NOISE_PERIOD_TABLE*: array[16, uint16] = [
    4'u16, 8, 16, 32, 64, 96, 128, 160,
    202, 254, 380, 508, 762, 1016, 2034, 4068
  ]

  DMC_RATE_TABLE*: array[16, uint16] = [
    428'u16, 380, 340, 320, 286, 254, 226, 214,
    190, 160, 142, 128, 106, 84, 72, 54
  ]

type
  PulseChannel* = object
    enabled*: bool
    isCh1*: bool
    duty*: uint8
    lengthHalt*: bool
    constVol*: bool
    volPeriod*: uint8
    envStart*: bool
    envDiv*: uint8
    envDecay*: uint8
    sweepEnable*: bool
    sweepPeriod*: uint8
    sweepNegate*: bool
    sweepShift*: uint8
    sweepReload*: bool
    sweepDiv*: uint8
    timerPeriod*: uint16
    timer*: uint16
    seqPos*: uint8
    lengthCounter*: uint8

  TriangleChannel* = object
    enabled*: bool
    controlFlag*: bool
    linearReloadVal*: uint8
    linearReloadFlag*: bool
    linearCounter*: uint8
    timerPeriod*: uint16
    timer*: uint16
    seqPos*: uint8
    lengthCounter*: uint8

  NoiseChannel* = object
    enabled*: bool
    lengthHalt*: bool
    constVol*: bool
    volPeriod*: uint8
    envStart*: bool
    envDiv*: uint8
    envDecay*: uint8
    mode*: bool
    period*: uint16
    timer*: uint16
    lfsr*: uint16
    lengthCounter*: uint8

  DmcChannel* = object
    enabled*: bool
    irqEnable*: bool
    loop*: bool
    rate*: uint16
    timer*: uint16
    outputLevel*: uint8
    sampleAddr*: uint16
    sampleLen*: uint16
    curAddr*: uint16
    bytesRemaining*: uint16
    sampleBuf*: uint8
    sampleBufEmpty*: bool
    shiftReg*: uint8
    bitsRemaining*: uint8
    silenceFlag*: bool
    irqFlag*: bool
    rom*: array[1024, uint8]

  Ricoh2A03Apu* = object
    pulse1*: PulseChannel
    pulse2*: PulseChannel
    triangle*: TriangleChannel
    noise*: NoiseChannel
    dmc*: DmcChannel
    mode5*: bool
    irqInhibit*: bool
    frameIrq*: bool
    frameCycle*: uint32
    oddCycle*: bool
    totalCycles*: uint32
    irqCount*: uint32

proc initApu*(apu: var Ricoh2A03Apu) =
  apu.pulse1 = PulseChannel(isCh1: true)
  apu.pulse2 = PulseChannel(isCh1: false)
  apu.triangle = TriangleChannel()
  apu.noise = NoiseChannel(lfsr: 1'u16)
  apu.dmc = DmcChannel(sampleBufEmpty: true, bitsRemaining: 8'u8, silenceFlag: true)
  apu.mode5 = false
  apu.irqInhibit = false
  apu.frameIrq = false
  apu.frameCycle = 0'u32
  apu.oddCycle = false
  apu.totalCycles = 0'u32
  apu.irqCount = 0'u32

proc clockEnvelope(lengthHalt, constVol: bool, volPeriod: uint8,
                   envStart: var bool, envDiv, envDecay: var uint8) {.inline.} =
  if not envStart:
    if envDiv == 0'u8:
      envDiv = volPeriod
      if envDecay > 0'u8:
        dec envDecay
      elif lengthHalt:
        envDecay = 15'u8
    else:
      dec envDiv
  else:
    envStart = false
    envDecay = 15'u8
    envDiv = volPeriod

proc sweepTargetPeriod(p: PulseChannel): uint16 {.inline.} =
  let delta = p.timerPeriod shr p.sweepShift
  if p.sweepNegate:
    if p.isCh1:
      if p.timerPeriod >= delta + 1'u16:
        result = p.timerPeriod - delta - 1'u16
      else:
        result = 0'u16
    else:
      if p.timerPeriod >= delta:
        result = p.timerPeriod - delta
      else:
        result = 0'u16
  else:
    result = p.timerPeriod + delta

proc pulseMuted(p: PulseChannel): bool {.inline.} =
  (p.timerPeriod < 8'u16) or (sweepTargetPeriod(p) > 0x7FF'u16)

proc clockSweep(p: var PulseChannel) =
  let target = sweepTargetPeriod(p)
  let muting = (p.timerPeriod < 8'u16) or (target > 0x7FF'u16)
  if p.sweepDiv == 0'u8 and p.sweepEnable and p.sweepShift > 0'u8 and not muting:
    p.timerPeriod = target
  if p.sweepDiv == 0'u8 or p.sweepReload:
    p.sweepDiv = p.sweepPeriod
    p.sweepReload = false
  else:
    dec p.sweepDiv

proc clockQuarterFrame(apu: var Ricoh2A03Apu) =
  clockEnvelope(apu.pulse1.lengthHalt, apu.pulse1.constVol, apu.pulse1.volPeriod,
                apu.pulse1.envStart, apu.pulse1.envDiv, apu.pulse1.envDecay)
  clockEnvelope(apu.pulse2.lengthHalt, apu.pulse2.constVol, apu.pulse2.volPeriod,
                apu.pulse2.envStart, apu.pulse2.envDiv, apu.pulse2.envDecay)
  clockEnvelope(apu.noise.lengthHalt, apu.noise.constVol, apu.noise.volPeriod,
                apu.noise.envStart, apu.noise.envDiv, apu.noise.envDecay)

  if apu.triangle.linearReloadFlag:
    apu.triangle.linearCounter = apu.triangle.linearReloadVal
  elif apu.triangle.linearCounter > 0'u8:
    dec apu.triangle.linearCounter
  if not apu.triangle.controlFlag:
    apu.triangle.linearReloadFlag = false

proc clockHalfFrame(apu: var Ricoh2A03Apu) =
  if not apu.pulse1.lengthHalt and apu.pulse1.lengthCounter > 0'u8:
    dec apu.pulse1.lengthCounter
  if not apu.pulse2.lengthHalt and apu.pulse2.lengthCounter > 0'u8:
    dec apu.pulse2.lengthCounter
  if not apu.triangle.controlFlag and apu.triangle.lengthCounter > 0'u8:
    dec apu.triangle.lengthCounter
  if not apu.noise.lengthHalt and apu.noise.lengthCounter > 0'u8:
    dec apu.noise.lengthCounter

  clockSweep(apu.pulse1)
  clockSweep(apu.pulse2)

proc fillDmcBuffer(d: var DmcChannel) =
  if d.sampleBufEmpty and d.bytesRemaining > 0'u16:
    let idx = int(d.curAddr and 0x3FF'u16)
    d.sampleBuf = d.rom[idx]
    d.sampleBufEmpty = false
    d.curAddr = (d.curAddr + 1'u16) and 0x3FF'u16
    dec d.bytesRemaining
    if d.bytesRemaining == 0'u16:
      if d.loop:
        d.curAddr = d.sampleAddr
        d.bytesRemaining = d.sampleLen
      elif d.irqEnable:
        d.irqFlag = true

proc writeReg*(apu: var Ricoh2A03Apu, addr16: uint16, val: uint8) =
  case addr16
  of 0x4000'u16:
    apu.pulse1.duty = (val shr 6) and 3'u8
    apu.pulse1.lengthHalt = (val and 0x20'u8) != 0'u8
    apu.pulse1.constVol = (val and 0x10'u8) != 0'u8
    apu.pulse1.volPeriod = val and 0x0F'u8
  of 0x4001'u16:
    apu.pulse1.sweepEnable = (val and 0x80'u8) != 0'u8
    apu.pulse1.sweepPeriod = (val shr 4) and 7'u8
    apu.pulse1.sweepNegate = (val and 0x08'u8) != 0'u8
    apu.pulse1.sweepShift = val and 7'u8
    apu.pulse1.sweepReload = true
  of 0x4002'u16:
    apu.pulse1.timerPeriod = (apu.pulse1.timerPeriod and 0x0700'u16) or uint16(val)
  of 0x4003'u16:
    apu.pulse1.timerPeriod = (apu.pulse1.timerPeriod and 0x00FF'u16) or (uint16(val and 7'u8) shl 8)
    if apu.pulse1.enabled:
      apu.pulse1.lengthCounter = LENGTH_TABLE[int(val shr 3)]
    apu.pulse1.seqPos = 0'u8
    apu.pulse1.envStart = true

  of 0x4004'u16:
    apu.pulse2.duty = (val shr 6) and 3'u8
    apu.pulse2.lengthHalt = (val and 0x20'u8) != 0'u8
    apu.pulse2.constVol = (val and 0x10'u8) != 0'u8
    apu.pulse2.volPeriod = val and 0x0F'u8
  of 0x4005'u16:
    apu.pulse2.sweepEnable = (val and 0x80'u8) != 0'u8
    apu.pulse2.sweepPeriod = (val shr 4) and 7'u8
    apu.pulse2.sweepNegate = (val and 0x08'u8) != 0'u8
    apu.pulse2.sweepShift = val and 7'u8
    apu.pulse2.sweepReload = true
  of 0x4006'u16:
    apu.pulse2.timerPeriod = (apu.pulse2.timerPeriod and 0x0700'u16) or uint16(val)
  of 0x4007'u16:
    apu.pulse2.timerPeriod = (apu.pulse2.timerPeriod and 0x00FF'u16) or (uint16(val and 7'u8) shl 8)
    if apu.pulse2.enabled:
      apu.pulse2.lengthCounter = LENGTH_TABLE[int(val shr 3)]
    apu.pulse2.seqPos = 0'u8
    apu.pulse2.envStart = true

  of 0x4008'u16:
    apu.triangle.controlFlag = (val and 0x80'u8) != 0'u8
    apu.triangle.linearReloadVal = val and 0x7F'u8
  of 0x400A'u16:
    apu.triangle.timerPeriod = (apu.triangle.timerPeriod and 0x0700'u16) or uint16(val)
  of 0x400B'u16:
    apu.triangle.timerPeriod = (apu.triangle.timerPeriod and 0x00FF'u16) or (uint16(val and 7'u8) shl 8)
    if apu.triangle.enabled:
      apu.triangle.lengthCounter = LENGTH_TABLE[int(val shr 3)]
    apu.triangle.linearReloadFlag = true

  of 0x400C'u16:
    apu.noise.lengthHalt = (val and 0x20'u8) != 0'u8
    apu.noise.constVol = (val and 0x10'u8) != 0'u8
    apu.noise.volPeriod = val and 0x0F'u8
  of 0x400E'u16:
    apu.noise.mode = (val and 0x80'u8) != 0'u8
    apu.noise.period = NOISE_PERIOD_TABLE[int(val and 0x0F'u8)]
  of 0x400F'u16:
    if apu.noise.enabled:
      apu.noise.lengthCounter = LENGTH_TABLE[int(val shr 3)]
    apu.noise.envStart = true

  of 0x4010'u16:
    apu.dmc.irqEnable = (val and 0x80'u8) != 0'u8
    if not apu.dmc.irqEnable:
      apu.dmc.irqFlag = false
    apu.dmc.loop = (val and 0x40'u8) != 0'u8
    apu.dmc.rate = DMC_RATE_TABLE[int(val and 0x0F'u8)]
  of 0x4011'u16:
    apu.dmc.outputLevel = val and 0x7F'u8
  of 0x4012'u16:
    apu.dmc.sampleAddr = (uint16(val) shl 6) and 0x3FF'u16
  of 0x4013'u16:
    apu.dmc.sampleLen = (uint16(val) shl 4) + 1'u16

  of 0x4015'u16:
    apu.dmc.irqFlag = false
    apu.pulse1.enabled = (val and 0x01'u8) != 0'u8
    if not apu.pulse1.enabled: apu.pulse1.lengthCounter = 0'u8
    apu.pulse2.enabled = (val and 0x02'u8) != 0'u8
    if not apu.pulse2.enabled: apu.pulse2.lengthCounter = 0'u8
    apu.triangle.enabled = (val and 0x04'u8) != 0'u8
    if not apu.triangle.enabled: apu.triangle.lengthCounter = 0'u8
    apu.noise.enabled = (val and 0x08'u8) != 0'u8
    if not apu.noise.enabled: apu.noise.lengthCounter = 0'u8
    apu.dmc.enabled = (val and 0x10'u8) != 0'u8
    if not apu.dmc.enabled:
      apu.dmc.bytesRemaining = 0'u16
    elif apu.dmc.bytesRemaining == 0'u16:
      apu.dmc.curAddr = apu.dmc.sampleAddr
      apu.dmc.bytesRemaining = apu.dmc.sampleLen
      fillDmcBuffer(apu.dmc)

  of 0x4017'u16:
    apu.mode5 = (val and 0x80'u8) != 0'u8
    apu.irqInhibit = (val and 0x40'u8) != 0'u8
    if apu.irqInhibit:
      apu.frameIrq = false
    apu.frameCycle = 0'u32
    if apu.mode5:
      clockQuarterFrame(apu)
      clockHalfFrame(apu)
  else:
    discard

proc readStatus*(apu: var Ricoh2A03Apu): uint8 =
  var s = 0'u8
  if apu.pulse1.lengthCounter > 0'u8: s = s or 0x01'u8
  if apu.pulse2.lengthCounter > 0'u8: s = s or 0x02'u8
  if apu.triangle.lengthCounter > 0'u8: s = s or 0x04'u8
  if apu.noise.lengthCounter > 0'u8: s = s or 0x08'u8
  if apu.dmc.bytesRemaining > 0'u16: s = s or 0x10'u8
  if apu.frameIrq: s = s or 0x40'u8
  if apu.dmc.irqFlag: s = s or 0x80'u8
  apu.frameIrq = false
  result = s

proc clockPulse(p: var PulseChannel) {.inline.} =
  if p.timer == 0'u16:
    p.timer = p.timerPeriod
    p.seqPos = (p.seqPos - 1'u8) and 7'u8
  else:
    dec p.timer

proc clockTriangle(t: var TriangleChannel) {.inline.} =
  if t.timer == 0'u16:
    t.timer = t.timerPeriod
    if t.lengthCounter > 0'u8 and t.linearCounter > 0'u8 and t.timerPeriod >= 2'u16:
      t.seqPos = (t.seqPos + 1'u8) and 31'u8
  else:
    dec t.timer

proc clockNoise(n: var NoiseChannel) {.inline.} =
  if n.timer == 0'u16:
    n.timer = n.period
    let tap = if n.mode: 6 else: 1
    let feedback = (n.lfsr xor (n.lfsr shr tap)) and 1'u16
    n.lfsr = (n.lfsr shr 1) or (feedback shl 14)
  else:
    dec n.timer

proc clockDmc(d: var DmcChannel) {.inline.} =
  if d.timer == 0'u16:
    d.timer = if d.rate > 0'u16: d.rate - 1'u16 else: 54'u16
    if not d.silenceFlag:
      if (d.shiftReg and 1'u8) != 0'u8:
        if d.outputLevel <= 125'u8:
          d.outputLevel += 2'u8
      else:
        if d.outputLevel >= 2'u8:
          d.outputLevel -= 2'u8
      d.shiftReg = d.shiftReg shr 1
    dec d.bitsRemaining
    if d.bitsRemaining == 0'u8:
      d.bitsRemaining = 8'u8
      if d.sampleBufEmpty:
        d.silenceFlag = true
      else:
        d.silenceFlag = false
        d.shiftReg = d.sampleBuf
        d.sampleBufEmpty = true
        fillDmcBuffer(d)
  else:
    dec d.timer

proc stepCycle*(apu: var Ricoh2A03Apu) =
  inc apu.totalCycles
  clockTriangle(apu.triangle)
  clockDmc(apu.dmc)

  if apu.oddCycle:
    clockPulse(apu.pulse1)
    clockPulse(apu.pulse2)
    clockNoise(apu.noise)
  apu.oddCycle = not apu.oddCycle

  inc apu.frameCycle
  if not apu.mode5:
    case apu.frameCycle
    of 7457'u32:
      clockQuarterFrame(apu)
    of 14913'u32:
      clockQuarterFrame(apu)
      clockHalfFrame(apu)
    of 22371'u32:
      clockQuarterFrame(apu)
    of 29829'u32:
      clockQuarterFrame(apu)
      clockHalfFrame(apu)
      if not apu.irqInhibit:
        apu.frameIrq = true
    of 29830'u32:
      if not apu.irqInhibit:
        apu.frameIrq = true
      apu.frameCycle = 0'u32
    else:
      discard
  else:
    case apu.frameCycle
    of 7457'u32:
      clockQuarterFrame(apu)
    of 14913'u32:
      clockQuarterFrame(apu)
      clockHalfFrame(apu)
    of 22371'u32:
      clockQuarterFrame(apu)
    of 37281'u32:
      clockQuarterFrame(apu)
      clockHalfFrame(apu)
    of 37282'u32:
      apu.frameCycle = 0'u32
    else:
      discard

  if apu.frameIrq or apu.dmc.irqFlag:
    inc apu.irqCount

proc mixSample*(apu: Ricoh2A03Apu): uint32 =
  var p1 = 0'u32
  if apu.pulse1.lengthCounter > 0'u8 and not pulseMuted(apu.pulse1):
    if DUTY_TABLE[int(apu.pulse1.duty)][int(apu.pulse1.seqPos)] != 0'u8:
      p1 = if apu.pulse1.constVol: uint32(apu.pulse1.volPeriod) else: uint32(apu.pulse1.envDecay)

  var p2 = 0'u32
  if apu.pulse2.lengthCounter > 0'u8 and not pulseMuted(apu.pulse2):
    if DUTY_TABLE[int(apu.pulse2.duty)][int(apu.pulse2.seqPos)] != 0'u8:
      p2 = if apu.pulse2.constVol: uint32(apu.pulse2.volPeriod) else: uint32(apu.pulse2.envDecay)

  let pulseSum = p1 + p2
  let pulseOut = if pulseSum > 0'u32:
    (9588'u32 * 32768'u32 div 100'u32 * pulseSum) div (8128'u32 + 100'u32 * pulseSum)
  else:
    0'u32

  let tri = if apu.triangle.lengthCounter > 0'u8 and apu.triangle.linearCounter > 0'u8:
    uint32(TRIANGLE_SEQ[int(apu.triangle.seqPos)])
  else:
    0'u32

  let noi = if apu.noise.lengthCounter > 0'u8 and (apu.noise.lfsr and 1'u16) == 0'u16:
    if apu.noise.constVol: uint32(apu.noise.volPeriod) else: uint32(apu.noise.envDecay)
  else:
    0'u32

  let dmc = uint32(apu.dmc.outputLevel)

  # Integer rational approximation to NES TND mixer:
  # tnd_sum = 3*tri + 2*noi + dmc  (scaled to avoid floats)
  let tndWeighted = tri * 3085'u32 + noi * 2065'u32 + dmc * 1111'u32
  let tndOut = if tndWeighted > 0'u32:
    (15979'u32 * (tndWeighted div 100'u32)) div (10000'u32 + (tndWeighted div 100'u32))
  else:
    0'u32

  result = pulseOut + tndOut
