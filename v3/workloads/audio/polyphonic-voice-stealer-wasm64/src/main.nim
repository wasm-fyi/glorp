import adsr, allocator

var
  gAlloc: VoiceAllocator
  gAudio: array[64, float32]

proc fnvU64(h: uint64, v: uint64): uint64 {.inline.} =
  result = (h xor v) * 1099511628211'u64

proc quantizeQ24(x: float32): int32 {.inline.} =
  var c = x
  if c < -1.99'f32: c = -1.99'f32
  elif c > 1.99'f32: c = 1.99'f32
  result = int32(c * 8388608.0'f32)

proc verifyKat(h0: uint64): tuple[ok: bool, h: uint64] =
  let params = initAdsrParams(48000.0'f32, 0.002'f32, 0.020'f32, 0.65'f32, 0.030'f32)
  gAlloc = initAllocator(params)
  var h = h0

  # 1. Fill all 16 voices with distinct notes -> 0 steals
  for i in 0 ..< 16:
    let slot = gAlloc.noteOn(uint8(48 + i), 0.8'f32)
    h = fnvU64(h, uint64(slot))
  if gAlloc.activeCount() != 16'u32 or gAlloc.stealCount != 0'u32:
    return (false, 0'u64)

  # 2. Retrigger note 52 -> 0 steals, retriggerCount == 1
  let reSlot = gAlloc.noteOn(52'u8, 0.9'f32)
  if reSlot != 4'i32 or gAlloc.stealCount != 0'u32 or gAlloc.retriggerCount != 1'u32:
    return (false, 0'u64)

  # 3. Render 160 samples so all 16 voices finish attack and reach decay/sustain,
  #    then release notes 49 and 55, render 64 samples so they decay below active voices,
  #    and trigger note 72: must steal one of the releasing voices (49 or 55).
  gAlloc.renderBlock(gAudio, 64)
  gAlloc.renderBlock(gAudio, 64)
  gAlloc.renderBlock(gAudio, 32)
  gAlloc.noteOff(49'u8)
  gAlloc.noteOff(55'u8)
  gAlloc.renderBlock(gAudio, 64)
  let stolenSlot = gAlloc.noteOn(72'u8, 0.85'f32)
  if stolenSlot != 1'i32 and stolenSlot != 7'i32:
    return (false, 0'u64)
  if gAlloc.stealCount != 1'u32:
    return (false, 0'u64)

  # 4. Sustain pedal hold test: noteOff keeps voice sounding until pedal release
  gAlloc.setSustainPedal(true)
  gAlloc.noteOff(60'u8)
  if gAlloc.voices[12].env.stage == esRelease:
    return (false, 0'u64)
  gAlloc.setSustainPedal(false)
  if gAlloc.voices[12].env.stage != esRelease:
    return (false, 0'u64)

  h = fnvU64(h, uint64(stolenSlot))
  h = fnvU64(h, uint64(gAlloc.stealCount))
  result = (true, h)

proc benchmark(): uint64 {.exportc.} =
  var h = 14695981039346656037'u64
  let kat = verifyKat(h)
  if not kat.ok:
    return 0xDEAD_BEEF_CAFE_0003'u64
  h = kat.h

  let params = initAdsrParams(48000.0'f32, 0.004'f32, 0.035'f32, 0.55'f32, 0.045'f32)
  gAlloc = initAllocator(params)

  var rng = 0x564F_4943_4531_3600'u64
  const NUM_BLOCKS = 96

  for blk in 0 ..< NUM_BLOCKS:
    # Deterministic polyphonic performance with sustain pedal & chord swells
    if blk == 16: gAlloc.setSustainPedal(true)
    if blk == 44: gAlloc.setSustainPedal(false)
    if blk == 60: gAlloc.setSustainPedal(true)
    if blk == 84: gAlloc.setSustainPedal(false)

    # Trigger 2-3 new notes per block to force frequent 16-voice stealing
    let eventsInBlk = if (blk mod 3) == 0: 3 else: 2
    for e in 0 ..< eventsInBlk:
      rng = rng * 6364136223846793005'u64 + 1442695040888963407'u64
      let note = uint8(36'u64 + ((rng shr 32) mod 48'u64))
      let vel = 0.45'f32 + float32((rng shr 40) and 0x3F'u64) * (0.55'f32 / 63.0'f32)
      let slot = gAlloc.noteOn(note, vel)
      h = fnvU64(h, uint64(slot))

      if ((rng shr 24) and 3'u64) != 0'u64:
        let offNote = uint8(36'u64 + ((rng shr 16) mod 48'u64))
        gAlloc.noteOff(offNote)

    gAlloc.renderBlock(gAudio, 32)
    h = fnvU64(h, uint64(gAlloc.activeCount()))
    h = fnvU64(h, uint64(gAlloc.stealCount))
    h = fnvU64(h, uint64(gAlloc.retriggerCount))
    for f in 0 ..< 32:
      h = fnvU64(h, uint64(uint32(quantizeQ24(gAudio[f]))))

  result = h
