import ar_types
import burg
import click_detect
import cholesky

proc glorp_heap_reset() {.importc, cdecl.}
proc XXH64(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}
proc sinf(x: float32): float32 {.importc, header: "<math.h>".}
proc cosf(x: float32): float32 {.importc, header: "<math.h>".}
proc expf(x: float32): float32 {.importc, header: "<math.h>".}
proc log10f(x: float32): float32
proc ar_clamp_frame_rsimd(x: ptr float32, n: int32) {.importc, cdecl.}

proc m64_reset() {.importc, cdecl.}
proc m64_upload_f32(slot: int32, idx: int32, src32: ptr float32, count: int32) {.importc, cdecl.}
proc m64_download_f32(slot: int32, idx: int32, dst32: ptr float32, count: int32) {.importc, cdecl.}
proc m64_ola_commit(idx: int32, frame32: ptr float32, win32: ptr float32, count: int32) {.importc, cdecl.}
proc m64_finalize_track(dst32: ptr float32, count: int32) {.importc, cdecl.}
proc m64_checksum_track(count: int32): uint64 {.importc, cdecl.}

const
  PI_F32 = 3.141592653589793'f32

var
  gTrackClean: array[TRACK_SAMPLES, float32]
  gTrackDegraded: array[TRACK_SAMPLES, float32]
  gTrackRestored: array[TRACK_SAMPLES, float32]
  gFrame: array[FRAME_LEN, float32]
  gResid: array[FRAME_LEN, float32]
  gHann: array[FRAME_LEN, float32]
  gArCoeffs: array[AR_ORDER + 1, float32]
  gSpans: array[MAX_CLICKS_PER_FRAME, ClickSpan]

proc log10f(x: float32): float32 =
  var v = x
  if v < 1e-12'f32: v = 1e-12'f32
  # Natural log via math.h logf imported inline
  proc logf(y: float32): float32 {.importc, header: "<math.h>".}
  logf(v) * 0.4342944819'f32

proc splitmix64(state: var uint64): uint64 {.inline.} =
  state += 0x9e3779b97f4a7c15'u64
  var z = state
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc randUniform(state: var uint64): float32 {.inline.} =
  let u = uint32(splitmix64(state) shr 40)
  float32(u) / 16777216.0'f32

proc initHannWindow() =
  for i in 0 ..< FRAME_LEN:
    let phase = (2.0'f32 * PI_F32 * float32(i)) / float32(FRAME_LEN - 1)
    gHann[i] = 0.5'f32 * (1.0'f32 - cosf(phase)) + 1e-4'f32

proc synthesizeVinylPassage(rng: var uint64) =
  ## Synthesizes a 32,768-sample multi-voice harmonic audio passage at 44.1 kHz
  ## (bowed string ensemble + piano plucks + bass + subtle vinyl rumble) and
  ## injects 112 realistic impulsive crackles/pops of widths 2..28 samples.
  let sr = 44100.0'f32
  for i in 0 ..< TRACK_SAMPLES:
    let t = float32(i) / sr
    let vibrato = 1.0'f32 + 0.004'f32 * sinf(2.0'f32 * PI_F32 * 5.2'f32 * t)
    # Rich harmonic bowed voice
    let f1 = 220.0'f32 * vibrato
    var s = 0.24'f32 * sinf(2.0'f32 * PI_F32 * f1 * t) +
            0.14'f32 * sinf(2.0'f32 * PI_F32 * 2.0'f32 * f1 * t + 0.4'f32) +
            0.07'f32 * sinf(2.0'f32 * PI_F32 * 3.0'f32 * f1 * t + 1.1'f32) +
            0.035'f32 * sinf(2.0'f32 * PI_F32 * 4.0'f32 * f1 * t)
    # Bass counterpoint
    let fBass = if (i div 8192) mod 2 == 0: 110.0'f32 else: 146.83'f32
    s += 0.22'f32 * sinf(2.0'f32 * PI_F32 * fBass * t) +
         0.08'f32 * sinf(2.0'f32 * PI_F32 * 2.0'f32 * fBass * t)
    # Periodic plucked piano transients every 4096 samples
    let notePos = float32(i and 4095) / sr
    let env = expf(-notePos * 18.0'f32)
    s += 0.16'f32 * env * (sinf(2.0'f32 * PI_F32 * 523.25'f32 * t) +
                          0.5'f32 * sinf(2.0'f32 * PI_F32 * 1046.5'f32 * t))
    # Subtle analog noise floor
    s += (randUniform(rng) - 0.5'f32) * 0.0012'f32
    gTrackClean[i] = s
    gTrackDegraded[i] = s

  # Inject 112 vinyl clicks & scratches away from frame edges
  for c in 0 ..< 112:
    let basePos = 180 + c * 288 + int(splitmix64(rng) mod 140'u64)
    let width = 2 + int(splitmix64(rng) mod 22'u64)
    let sign = if (c and 1) == 0: 1.0'f32 else: -1.0'f32
    let amp = 0.45'f32 + 0.55'f32 * randUniform(rng)
    for k in 0 ..< width:
      let p = basePos + k
      if p >= 64 and p < TRACK_SAMPLES - 64:
        let decay = expf(-float32(k) * 0.24'f32)
        let ring = cosf(float32(k) * 1.15'f32)
        gTrackDegraded[p] += sign * amp * decay * ring

proc fnvMix64(h: uint64, v: uint64): uint64 {.inline.} =
  var z = h xor v
  z = (z xor (z shr 30)) * 0xbf58476d1ce4e5b9'u64
  z = (z xor (z shr 27)) * 0x94d049bb133111eb'u64
  z xor (z shr 31)

proc benchmark*(): uint64 {.exportc.} =
  glorp_heap_reset()
  m64_reset()
  initHannWindow()

  var rng = 0x76696e796c415231'u64
  synthesizeVinylPassage(rng)

  # Upload degraded and clean reference tracks to Wasm 3.0 memory64 arena
  m64_upload_f32(0, 0, addr gTrackDegraded[0], int32(TRACK_SAMPLES))
  m64_upload_f32(2, 0, addr gTrackClean[0], int32(TRACK_SAMPLES))

  var totalClicksDetected: int32 = 0
  var totalSamplesRepaired: int32 = 0
  var h = 14695981039346656037'u64

  # Process overlapping frames (63 frames of 1024 samples, hop 512)
  var frameStart = 0
  while frameStart + FRAME_LEN <= TRACK_SAMPLES:
    m64_download_f32(0, int32(frameStart), addr gFrame[0], int32(FRAME_LEN))

    # Two-pass Burg AR estimation + click detection + Cholesky gap interpolation:
    # Pass 1 identifies severe impulsive spikes; Pass 2 re-estimates clean AR
    # parameters on the repaired frame and refines residual spans.
    for pass in 0 ..< 2:
      let errVar = estimateBurgAR(gFrame, int32(FRAME_LEN), int32(AR_ORDER), gArCoeffs)
      let numSpans = detectClicks(gFrame, int32(FRAME_LEN), gArCoeffs, int32(AR_ORDER),
                                  gResid, gSpans)
      for sIdx in 0 ..< int(numSpans):
        let sp = gSpans[sIdx]
        let repaired = solveGapCholesky(gFrame, sp.startIdx, sp.endIdx,
                                        gArCoeffs, int32(AR_ORDER))
        if pass == 0:
          totalClicksDetected += 1
          totalSamplesRepaired += repaired
      if pass == 1:
        h = fnvMix64(h, uint64(int32(errVar * 1000000.0'f32)))

    ar_clamp_frame_rsimd(addr gFrame[0], int32(FRAME_LEN))
    m64_ola_commit(int32(frameStart), addr gFrame[0], addr gHann[0], int32(FRAME_LEN))
    frameStart += HOP_LEN

  # Normalize overlap-add result inside memory64 and pull back for SNR verification
  m64_finalize_track(addr gTrackRestored[0], int32(TRACK_SAMPLES))

  var noiseBefore = 0.0'f32
  var noiseAfter = 0.0'f32
  for i in 128 ..< TRACK_SAMPLES - 128:
    let db = gTrackDegraded[i] - gTrackClean[i]
    let da = gTrackRestored[i] - gTrackClean[i]
    noiseBefore += db * db
    noiseAfter += da * da

  let snrGainDb = 10.0'f32 * log10f((noiseBefore + 1e-9'f32) / (noiseAfter + 1e-9'f32))
  let m64Hash = m64_checksum_track(int32(TRACK_SAMPLES))

  # Quantize restored signal to 16-bit PCM before XXH64 for cross-engine bit-exactness
  var pcmBuf: array[1024, int16]
  var xxhAcc = 0x123456789abcdef0'u64
  var pos = 0
  while pos < TRACK_SAMPLES:
    for k in 0 ..< 1024:
      let q = int32(gTrackRestored[pos + k] * 16384.0'f32)
      pcmBuf[k] = int16(if q < -32767: -32767 elif q > 32767: 32767 else: q)
    xxhAcc = XXH64(addr pcmBuf[0], csize_t(sizeof(pcmBuf)), xxhAcc)
    pos += 1024

  h = fnvMix64(h, m64Hash)
  h = fnvMix64(h, xxhAcc)
  h = fnvMix64(h, uint64(totalClicksDetected))
  h = fnvMix64(h, uint64(totalSamplesRepaired))
  h = fnvMix64(h, uint64(int32(snrGainDb * 100.0'f32)))
  h
