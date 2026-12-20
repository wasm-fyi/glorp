import apu

proc glorp_heap_reset() {.importc.}

var
  gApu: Ricoh2A03Apu

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc seedDmcRom(a: var Ricoh2A03Apu) =
  # Generate deterministic 1-bit delta-modulated waveforms (kick/tom/snare)
  var phase = 0'u32
  for i in 0 ..< 1024:
    let env = 1023 - i
    let freq = 20'u32 + uint32(i shr 4)
    phase += freq
    var bits = 0'u8
    for b in 0 ..< 8:
      let s = ((phase + uint32(b * 3)) and 63'u32)
      let up = (s < 32'u32) and ((env and 31) > 4)
      if up:
        bits = bits or (1'u8 shl b)
    a.dmc.rom[i] = bits

const
  PULSE1_NOTES: array[16, uint16] = [
    253'u16, 225, 200, 189, 168, 150, 134, 126,
    112, 100, 126, 150, 168, 200, 225, 253
  ]
  TRI_NOTES: array[16, uint16] = [
    507'u16, 507, 451, 451, 380, 380, 338, 338,
    301, 301, 253, 253, 338, 380, 451, 507
  ]

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  initApu(gApu)
  seedDmcRom(gApu)

  var h = 14695981039346656037'u64

  # Enable all 5 channels
  writeReg(gApu, 0x4015'u16, 0x1F'u8)
  # Start in 4-step frame counter mode with IRQ enabled
  writeReg(gApu, 0x4017'u16, 0x00'u8)

  for step in 0 ..< 16:
    let p1 = PULSE1_NOTES[step]
    let p2 = (p1 * 3'u16) shr 2
    let tri = TRI_NOTES[step]

    # Pulse 1: alternating duty, decay envelope, sweep on even steps
    writeReg(gApu, 0x4000'u16, uint8(((step and 3) shl 6) or 0x0C))
    let sweepReg = if (step and 2) == 0: 0x89'u8 else: 0x9A'u8 # down vs up sweep
    writeReg(gApu, 0x4001'u16, sweepReg)
    writeReg(gApu, 0x4002'u16, uint8(p1 and 0xFF'u16))
    writeReg(gApu, 0x4003'u16, uint8(0x28 or ((p1 shr 8) and 7'u16)))

    # Pulse 2: constant volume + opposite sweep
    writeReg(gApu, 0x4004'u16, uint8((((step + 1) and 3) shl 6) or 0x19))
    writeReg(gApu, 0x4005'u16, 0x82'u8)
    writeReg(gApu, 0x4006'u16, uint8(p2 and 0xFF'u16))
    writeReg(gApu, 0x4007'u16, uint8(0x30 or ((p2 shr 8) and 7'u16)))

    # Triangle bassline
    writeReg(gApu, 0x4008'u16, 0x40'u8)
    writeReg(gApu, 0x400A'u16, uint8(tri and 0xFF'u16))
    writeReg(gApu, 0x400B'u16, uint8(0x18 or ((tri shr 8) and 7'u16)))

    # Noise percussion (alternate mode 0 long LFSR & mode 1 short LFSR)
    let nMode = if (step and 1) == 0: 0x00'u8 else: 0x80'u8
    writeReg(gApu, 0x400C'u16, 0x04'u8)
    writeReg(gApu, 0x400E'u16, nMode or uint8(3 + (step and 7)))
    writeReg(gApu, 0x400F'u16, 0x08'u8)

    # Trigger DMC sample every 4 steps; switch to 5-step mode at step 8
    if (step and 3) == 0:
      writeReg(gApu, 0x4010'u16, if step >= 8: 0xCF'u8 else: 0x8D'u8)
      writeReg(gApu, 0x4011'u16, 0x40'u8)
      writeReg(gApu, 0x4012'u16, uint8(step and 0x0F))
      writeReg(gApu, 0x4013'u16, 0x08'u8) # 129 bytes
      writeReg(gApu, 0x4015'u16, 0x1F'u8)

    if step == 8:
      writeReg(gApu, 0x4017'u16, 0x80'u8) # 5-step mode immediate clock

    # Run 3200 CPU cycles per musical step, sampling PCM every 40 cycles
    for c in 0 ..< 3200:
      stepCycle(gApu)
      if (c mod 40) == 0:
        let s = mixSample(gApu)
        h = fnv64(h, uint64(s))

    let status = readStatus(gApu)
    h = fnv64(h, uint64(status))
    h = fnv64(h, uint64(gApu.pulse1.timerPeriod))
    h = fnv64(h, uint64(gApu.noise.lfsr))
    h = fnv64(h, uint64(gApu.dmc.outputLevel))

  h = fnv64(h, uint64(gApu.irqCount))
  h = fnv64(h, uint64(gApu.totalCycles))
  result = h
