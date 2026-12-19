{.push checks: off.}
{.compile: "../../../../shared/wasm_shim/glorp_shim.c".}
{.compile: "../../../../shared/wasm_shim/glorp_math_fmt.c".}

proc sinf*(x: float32): float32 {.importc, header: "<math.h>".}
proc cosf*(x: float32): float32 {.importc, header: "<math.h>".}
proc sqrtf*(x: float32): float32 {.importc, header: "<math.h>".}
proc powf*(x, y: float32): float32 {.importc, header: "<math.h>".}
proc atan2*(y, x: float64): float64 {.importc, header: "<math.h>".}
proc fabsf*(x: float32): float32 {.importc, header: "<math.h>".}

proc chroma_fold_12_relaxed*(cqt_bins, fold_mat, chroma_out: ptr float32, n_cqt: cint) {.importc, cdecl.}
proc chroma_dot12_relaxed*(chroma12, tmpl12: ptr float32): float32 {.importc, cdecl.}

const
  BINS_PER_OCT* = 36 # 3 sub-bins per semitone for fine tuning resolution
  OCTAVES* = 7
  N_CQT* = BINS_PER_OCT * OCTAVES # 252 bins
  N_FRAMES* = 32
  N_CHORDS* = 48 # 12 Maj, 12 Min, 12 Dom7, 12 Min7
  FRAME_LEN* = 1024
  FS_HZ* = 22050.0'f32
  PI32* = 3.14159265358979323846'f32

type
  ChromaEngine* = object
    cqt_freqs*: array[N_CQT, float32]
    fold_mat*: array[12 * N_CQT, float32]
    templates*: array[N_CHORDS * 12, float32]
    cqt_frames*: array[N_FRAMES * N_CQT, float32]
    chroma_frames*: array[N_FRAMES * 12, float32]
    pcm_buf*: array[FRAME_LEN, float32]
    hann*: array[FRAME_LEN, float32]
    decoded_chords*: array[N_FRAMES, int32]
    tuning_cents*: float32

proc initChordTemplates(eng: var ChromaEngine) =
  # Pitch-class chord templates with 2nd/3rd harmonic overtone enrichment
  let maj_iv = [0, 4, 7]
  let min_iv = [0, 3, 7]
  let dom7_iv = [0, 4, 7, 10]
  let min7_iv = [0, 3, 7, 10]

  for q in 0 ..< 4:
    for root in 0 ..< 12:
      let base = (q * 12 + root) * 12
      for c in 0 ..< 12:
        eng.templates[base + c] = 0.0'f32

      if q == 0:
        for t in maj_iv:
          eng.templates[base + ((root + t) mod 12)] += 1.0'f32
          eng.templates[base + ((root + t + 7) mod 12)] += 0.28'f32
      elif q == 1:
        for t in min_iv:
          eng.templates[base + ((root + t) mod 12)] += 1.0'f32
          eng.templates[base + ((root + t + 7) mod 12)] += 0.28'f32
      elif q == 2:
        for t in dom7_iv:
          eng.templates[base + ((root + t) mod 12)] += 0.90'f32
          eng.templates[base + ((root + t + 7) mod 12)] += 0.22'f32
      else:
        for t in min7_iv:
          eng.templates[base + ((root + t) mod 12)] += 0.90'f32
          eng.templates[base + ((root + t + 7) mod 12)] += 0.22'f32

      var norm2 = 0.0'f32
      for c in 0 ..< 12:
        let v = eng.templates[base + c]
        norm2 += v * v
      let inv = 1.0'f32 / sqrtf(norm2 + 1e-8'f32)
      for c in 0 ..< 12:
        eng.templates[base + c] *= inv

proc initCqtGrid(eng: var ChromaEngine) =
  # C1 = MIDI 24 = 32.7032 Hz at A4=440 Hz
  let f_min = 32.70319566'f32
  for b in 0 ..< N_CQT:
    eng.cqt_freqs[b] = f_min * powf(2.0'f32, float32(b) / float32(BINS_PER_OCT))
  for n in 0 ..< FRAME_LEN:
    eng.hann[n] = 0.5'f32 * (1.0'f32 - cosf(2.0'f32 * PI32 * float32(n) / float32(FRAME_LEN - 1)))

proc synthProgressionFrame(eng: var ChromaEngine, frame_idx: int) =
  # 8-chord progression (4 frames per chord), slightly sharp A4 = 445.0 Hz
  let chord_roots = [0, 7, 9, 5, 2, 7, 0, 3] # C, G, Am, F, Dm7, G7, C, Eb
  let chord_types = [0, 2, 1, 0, 3, 2, 0, 0] # Maj, Dom7, Min, Maj, Min7, Dom7, Maj, Maj
  let chord_idx = (frame_idx div 4) mod 8
  let root = chord_roots[chord_idx]
  let ctype = chord_types[chord_idx]

  var notes: array[4, int]
  var n_notes = 3
  notes[0] = 48 + root # C3..B3
  if ctype == 0:
    notes[1] = notes[0] + 4; notes[2] = notes[0] + 7
  elif ctype == 1:
    notes[1] = notes[0] + 4 - 1; notes[2] = notes[0] + 7
  elif ctype == 2:
    notes[1] = notes[0] + 4; notes[2] = notes[0] + 7; notes[3] = notes[0] + 10; n_notes = 4
  else:
    notes[1] = notes[0] + 3; notes[2] = notes[0] + 7; notes[3] = notes[0] + 10; n_notes = 4

  let a4_tuned = 445.0'f32 # +19.56 cents sharp tuning test
  for n in 0 ..< FRAME_LEN:
    eng.pcm_buf[n] = 0.0'f32

  for ni in 0 ..< n_notes:
    let midi = notes[ni]
    let f0 = a4_tuned * powf(2.0'f32, float32(midi - 69) / 12.0'f32)
    for h in 1 .. 4:
      let fh = f0 * float32(h)
      if fh >= FS_HZ * 0.46'f32:
        continue
      let amp = 0.35'f32 / float32(h * h)
      let w = 2.0'f32 * PI32 * fh / FS_HZ
      for n in 0 ..< FRAME_LEN:
        eng.pcm_buf[n] += amp * sinf(w * float32(n) + float32(frame_idx) * 0.25'f32)

  for n in 0 ..< FRAME_LEN:
    eng.pcm_buf[n] *= eng.hann[n]

proc computeCqtFrame(eng: var ChromaEngine, frame_idx: int) =
  let out_off = frame_idx * N_CQT
  # Evaluate Goertzel-style / windowed complex resonator projection for each CQT bin
  for b in 0 ..< N_CQT:
    let f = eng.cqt_freqs[b]
    if f > FS_HZ * 0.48'f32:
      eng.cqt_frames[out_off + b] = 0.0'f32
      continue
    # Window length inversely proportional to frequency, clamped to FRAME_LEN
    let q_const = 1.0'f32 / (powf(2.0'f32, 1.0'f32 / float32(BINS_PER_OCT)) - 1.0'f32)
    var nk = int(FS_HZ * q_const * 0.45'f32 / f)
    if nk < 32: nk = 32
    if nk > FRAME_LEN: nk = FRAME_LEN
    let start = (FRAME_LEN - nk) shr 1
    let w = 2.0'f32 * PI32 * f / FS_HZ
    var re = 0.0'f32
    var im = 0.0'f32
    let inv_nk = 1.0'f32 / float32(nk)
    for j in 0 ..< nk:
      let s = eng.pcm_buf[start + j]
      let ang = w * float32(j)
      re += s * cosf(ang)
      im -= s * sinf(ang)
    eng.cqt_frames[out_off + b] = sqrtf(re * re + im * im) * inv_nk

proc estimateTuningCents(eng: var ChromaEngine): float32 =
  # Sub-semitone phase histogram over 3 sub-bins per semitone (0, +33c, -33c)
  var sum_cos = 0.0'f32
  var sum_sin = 0.0'f32
  for f in 0 ..< N_FRAMES:
    let off = f * N_CQT
    for b in 0 ..< N_CQT:
      let mag = eng.cqt_frames[off + b]
      let sub = b mod 3
      let angle = 2.0'f32 * PI32 * float32(sub) / 3.0'f32
      sum_cos += mag * cosf(angle)
      sum_sin += mag * sinf(angle)
  let theta = float32(atan2(float64(sum_sin), float64(sum_cos)))
  (theta / (2.0'f32 * PI32)) * 100.0'f32

proc buildTuningFoldMatrix(eng: var ChromaEngine, tuning_cents: float32) =
  for i in 0 ..< 12 * N_CQT:
    eng.fold_mat[i] = 0.0'f32

  let bin_shift = (tuning_cents / 100.0'f32) * 3.0'f32
  for b in 0 ..< N_CQT:
    let oct_weight = if b < 36: 0.45'f32 elif b > 216: 0.55'f32 else: 1.0'f32
    let f_semi = (float32(b) - bin_shift) / 3.0'f32
    var pc0 = int(f_semi + 120.0'f32) mod 12
    let frac = f_semi - float32(int(f_semi + 120.0'f32) - 120)
    if frac >= 0.0'f32:
      let pc1 = (pc0 + 1) mod 12
      let w1 = frac
      let w0 = 1.0'f32 - w1
      eng.fold_mat[pc0 * N_CQT + b] += oct_weight * w0
      eng.fold_mat[pc1 * N_CQT + b] += oct_weight * w1
    else:
      let pc_prev = (pc0 + 11) mod 12
      let w1 = -frac
      let w0 = 1.0'f32 - w1
      eng.fold_mat[pc0 * N_CQT + b] += oct_weight * w0
      eng.fold_mat[pc_prev * N_CQT + b] += oct_weight * w1

proc runChromagramAndChords*(eng: var ChromaEngine) =
  initChordTemplates(eng)
  initCqtGrid(eng)

  for f in 0 ..< N_FRAMES:
    synthProgressionFrame(eng, f)
    computeCqtFrame(eng, f)

  eng.tuning_cents = estimateTuningCents(eng)
  buildTuningFoldMatrix(eng, eng.tuning_cents)

  # Fold 252-bin CQT into 12-bin chromagram using Wasm 3.0 relaxed-simd FMA
  for f in 0 ..< N_FRAMES:
    let cqt_ptr = addr eng.cqt_frames[f * N_CQT]
    let chr_ptr = addr eng.chroma_frames[f * 12]
    chroma_fold_12_relaxed(cqt_ptr, addr eng.fold_mat[0], chr_ptr, cint(N_CQT))

    # Temporal smoothing + L2 normalization
    if f > 0:
      let prev_off = (f - 1) * 12
      let cur_off = f * 12
      for c in 0 ..< 12:
        eng.chroma_frames[cur_off + c] = 0.72'f32 * eng.chroma_frames[cur_off + c] +
                                         0.28'f32 * eng.chroma_frames[prev_off + c]

    var n2 = 0.0'f32
    let off = f * 12
    for c in 0 ..< 12:
      let v = eng.chroma_frames[off + c]
      n2 += v * v
    let inv = 1.0'f32 / sqrtf(n2 + 1e-10'f32)
    for c in 0 ..< 12:
      eng.chroma_frames[off + c] *= inv

  # Viterbi-smoothed chord sequence decoding over 48 templates
  var dp_prev: array[N_CHORDS, float32]
  var dp_cur: array[N_CHORDS, float32]
  var backptr: array[N_FRAMES * N_CHORDS, int32]

  for ch in 0 ..< N_CHORDS:
    dp_prev[ch] = chroma_dot12_relaxed(addr eng.chroma_frames[0], addr eng.templates[ch * 12])
    backptr[ch] = -1

  for f in 1 ..< N_FRAMES:
    for ch in 0 ..< N_CHORDS:
      let obs = chroma_dot12_relaxed(addr eng.chroma_frames[f * 12], addr eng.templates[ch * 12])
      var best_s = -1e9'f32
      var best_p = 0'i32
      for prev_ch in 0 ..< N_CHORDS:
        let trans = if prev_ch == ch: 0.16'f32 else: -0.04'f32
        let cand = dp_prev[prev_ch] + trans
        if cand > best_s:
          best_s = cand
          best_p = int32(prev_ch)
      dp_cur[ch] = best_s + obs
      backptr[f * N_CHORDS + ch] = best_p
    for ch in 0 ..< N_CHORDS:
      dp_prev[ch] = dp_cur[ch]

  var best_end = 0'i32
  for ch in 1 ..< N_CHORDS:
    if dp_prev[ch] > dp_prev[best_end]:
      best_end = int32(ch)

  var cur = best_end
  var fi = N_FRAMES - 1
  while fi >= 0:
    eng.decoded_chords[fi] = cur
    cur = backptr[fi * N_CHORDS + int(cur)]
    dec fi
