import cic_codec

proc glorp_heap_reset() {.importc.}

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc verifyKat(): uint64 =
  var codec = initCodec(256)
  # 8 frames of constant all-1s on ch0, all-0s on ch1, alternating 0xAAAAAAAA on ch2, 0xCCCCCCCC on ch3
  var pdm = newSeq[uint32](8 * 8)
  for f in 0 ..< 8:
    for half in 0 ..< 2:
      pdm[f * 8 + half * 4 + 0] = 0xFFFFFFFF'u32
      pdm[f * 8 + half * 4 + 1] = 0x00000000'u32
      pdm[f * 8 + half * 4 + 2] = 0xAAAAAAAA'u32
      pdm[f * 8 + half * 4 + 3] = 0xCCCCCCCC'u32

  let (pcm, slots) = processAudioBlock(codec, pdm, applyDcBlock = false)
  # Steady state reached by frame 4 (3-stage comb settles in 3 frames):
  # +1 * 64^3 * 32 = 8,388,608 -> clamped to +8,388,607; -1 -> -8,388,608; alternating -> 0
  let base = 5 * 4
  if pcm[base + 0] != 8388607: return 0xDEAD0001'u64
  if pcm[base + 1] != -8388608: return 0xDEAD0002'u64
  if pcm[base + 2] != 0: return 0xDEAD0003'u64
  if pcm[base + 3] != 0: return 0xDEAD0004'u64

  # Verify Philips I2S 32-bit slot packing (MSB 24-bit shifted by 7)
  let expectedSlot0 = uint32(8388607 and 0x00FFFFFF) shl 7
  if slots[base + 0] != expectedSlot0: return 0xDEAD0005'u64
  0'u64

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()

  let err = verifyKat()
  if err != 0'u64:
    return err

  var h = 14695981039346656037'u64

  # Mode 0: DC levels (without DC blocker)
  var dcCodec = initCodec(256)
  let dcPdm = generatePdmTestFrames(64, 0)
  let (dcPcm, dcSlots) = processAudioBlock(dcCodec, dcPdm, applyDcBlock = false)
  # Settled ch0 (+0.5 FS) must be strictly positive, ch1 (-0.5 FS) negative, ch2 near zero
  if dcPcm[60 * 4 + 0] <= 1000000 or dcPcm[60 * 4 + 1] >= -1000000:
    return 0xDEAD0010'u64
  for i in 0 ..< dcPcm.len:
    h = fnv64(h, uint64(uint32(dcPcm[i])))
    h = fnv64(h, uint64(dcSlots[i]))

  # Modes 1 & 2: Multi-tone 1..7 kHz & swept chirp across 4 MEMS mic channels (480 frames = 10ms @ 48kHz)
  var acCodec = initCodec(288) # +1.0 dB digital gain
  for mode in [1, 2]:
    let pdm = generatePdmTestFrames(240, mode)
    let (pcm, slots) = processAudioBlock(acCodec, pdm, applyDcBlock = true)
    var energy: array[4, uint64]
    for f in 8 ..< 240:
      for ch in 0 ..< 4:
        let s = pcm[f * 4 + ch]
        energy[ch] += uint64(abs(int64(s)))
    for ch in 0 ..< 4:
      if energy[ch] == 0'u64:
        return 0xDEAD0020'u64 or uint64(ch)
      h = fnv64(h, energy[ch])
    for i in 0 ..< pcm.len:
      h = fnv64(h, uint64(uint32(pcm[i])))
      h = fnv64(h, uint64(slots[i]))

  h = fnv64(h, acCodec.regs.frameCount)
  h = fnv64(h, acCodec.regs.clipCount)
  result = h
