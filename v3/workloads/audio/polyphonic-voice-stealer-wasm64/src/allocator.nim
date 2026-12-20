import adsr

const
  MAX_VOICES* = 16

func buildMidiPhaseTable(sampleRate: float64): array[128, float32] {.compileTime.} =
  # Exact 12-TET frequency table computed at compile time (440 * 2^((n-69)/12) / sampleRate)
  let stepRatio = 1.0594630943592953'f64 # 2^(1/12)
  var freqs: array[128, float64]
  freqs[69] = 440.0'f64
  for i in 70 .. 127:
    freqs[i] = freqs[i - 1] * stepRatio
  for i in countdown(68, 0):
    freqs[i] = freqs[i + 1] / stepRatio
  for i in 0 .. 127:
    result[i] = float32(freqs[i] / sampleRate)

const MIDI_PHASE_INC = buildMidiPhaseTable(48000.0'f64)

type
  Voice* = object
    note*: uint8
    heldKey*: bool
    sustained*: bool
    age*: uint64
    phase*: float32
    phaseInc*: float32
    env*: AdsrEnv

  VoiceAllocator* = object
    voices*: array[MAX_VOICES, Voice]
    params*: AdsrParams
    clock*: uint64
    sustainPedal*: bool
    stealCount*: uint32
    retriggerCount*: uint32
    allocCount*: uint32

proc initAllocator*(params: AdsrParams): VoiceAllocator =
  result.params = params
  result.clock = 0'u64
  result.sustainPedal = false
  result.stealCount = 0'u32
  result.retriggerCount = 0'u32
  result.allocCount = 0'u32
  for i in 0 ..< MAX_VOICES:
    result.voices[i].note = 0'u8
    result.voices[i].heldKey = false
    result.voices[i].sustained = false
    result.voices[i].age = 0'u64
    result.voices[i].phase = 0.0'f32
    result.voices[i].phaseInc = 0.0'f32
    result.voices[i].env.reset()

proc activeCount*(va: VoiceAllocator): uint32 =
  var cnt = 0'u32
  for i in 0 ..< MAX_VOICES:
    if va.voices[i].env.stage != esIdle:
      inc cnt
  result = cnt

proc noteOn*(va: var VoiceAllocator, note: uint8, velNorm: float32): int32 =
  let n = note and 0x7F'u8
  inc va.clock
  inc va.allocCount

  # 1. Retrigger existing voice assigned to the same MIDI note
  for i in 0 ..< MAX_VOICES:
    if va.voices[i].env.stage != esIdle and va.voices[i].note == n:
      va.voices[i].heldKey = true
      va.voices[i].sustained = false
      va.voices[i].age = va.clock
      va.voices[i].phaseInc = MIDI_PHASE_INC[int(n)]
      va.voices[i].env.trigger(velNorm)
      inc va.retriggerCount
      return int32(i)

  # 2. Allocate a free (idle) voice
  var chosen = -1
  for i in 0 ..< MAX_VOICES:
    if va.voices[i].env.stage == esIdle:
      chosen = i
      break

  if chosen < 0:
    # 3. Prefer stealing the quietest releasing voice (tie-break by oldest)
    var bestRelIdx = -1
    var bestRelScore = 1.0e9'f32
    for i in 0 ..< MAX_VOICES:
      if va.voices[i].env.stage == esRelease:
        let ageBias = float32(va.voices[i].age) * 1.0e-6'f32
        let score = va.voices[i].env.level + ageBias
        if score < bestRelScore:
          bestRelScore = score
          bestRelIdx = i

    if bestRelIdx >= 0:
      chosen = bestRelIdx
    else:
      # 4. All voices actively sounding: steal quietest + oldest active voice
      var bestActIdx = 0
      var bestActScore = 1.0e9'f32
      for i in 0 ..< MAX_VOICES:
        let ageBias = float32(va.voices[i].age) * 2.0e-5'f32
        let score = va.voices[i].env.level + ageBias
        if score < bestActScore:
          bestActScore = score
          bestActIdx = i
      chosen = bestActIdx

    inc va.stealCount

  va.voices[chosen].note = n
  va.voices[chosen].heldKey = true
  va.voices[chosen].sustained = false
  va.voices[chosen].age = va.clock
  va.voices[chosen].phase = 0.0'f32
  va.voices[chosen].phaseInc = MIDI_PHASE_INC[int(n)]
  va.voices[chosen].env.trigger(velNorm)
  result = int32(chosen)

proc noteOff*(va: var VoiceAllocator, note: uint8) =
  let n = note and 0x7F'u8
  for i in 0 ..< MAX_VOICES:
    if va.voices[i].env.stage != esIdle and va.voices[i].note == n:
      va.voices[i].heldKey = false
      if va.sustainPedal:
        va.voices[i].sustained = true
      else:
        va.voices[i].env.release()

proc setSustainPedal*(va: var VoiceAllocator, down: bool) =
  va.sustainPedal = down
  if not down:
    for i in 0 ..< MAX_VOICES:
      if va.voices[i].sustained and not va.voices[i].heldKey:
        va.voices[i].sustained = false
        va.voices[i].env.release()

proc renderBlock*(va: var VoiceAllocator, outBuf: var openArray[float32], nFrames: int) =
  for f in 0 ..< nFrames:
    outBuf[f] = 0.0'f32

  for i in 0 ..< MAX_VOICES:
    if va.voices[i].env.stage == esIdle:
      continue
    var p = va.voices[i].phase
    let dp = va.voices[i].phaseInc
    for f in 0 ..< nFrames:
      let amp = va.voices[i].env.step(va.params)
      if va.voices[i].env.stage == esIdle:
        break
      # Rich harmonic triangle+saw hybrid wave (1st + 2nd harmonic)
      let tri = 1.0'f32 - 4.0'f32 * abs(p - 0.5'f32)
      let saw = 2.0'f32 * p - 1.0'f32
      outBuf[f] += (0.7'f32 * tri + 0.3'f32 * saw) * amp * 0.16'f32
      p += dp
      if p >= 1.0'f32:
        p -= 1.0'f32
    va.voices[i].phase = p
