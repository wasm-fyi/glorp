import chirp_z

proc glorp_heap_reset*() {.importc, cdecl.}
proc XXH64*(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}

var
  g_ws: CztScratch
  g_in_re: array[2048, float32]
  g_in_im: array[2048, float32]
  g_spec_re: array[2048, float32]
  g_spec_im: array[2048, float32]
  g_rec_re: array[2048, float32]
  g_rec_im: array[2048, float32]

proc mix64(h, v: uint64): uint64 =
  (h xor v) * 1099511628211'u64

proc synthFormantFrame(n: int, seed: uint32) =
  let fs = 44100.0'f32
  let f0 = 138.59'f32 + float32(seed and 7'u32) * 11.0'f32
  for i in 0 ..< n:
    let t = float32(i) / fs
    let win = 0.5'f32 * (1.0'f32 - cosf((2.0'f32 * PI32 * float32(i)) / float32(n - 1)))
    # Vowel formant resonances around 730 Hz, 1090 Hz, 2440 Hz
    let sig = 0.55'f32 * sinf(2.0'f32 * PI32 * f0 * t) +
              0.42'f32 * sinf(2.0'f32 * PI32 * 733.0'f32 * t + 0.3'f32) * expf(-t * 18.0'f32) +
              0.31'f32 * sinf(2.0'f32 * PI32 * 1093.0'f32 * t) +
              0.19'f32 * cosf(2.0'f32 * PI32 * 2441.0'f32 * t)
    g_in_re[i] = sig * win
    g_in_im[i] = 0.0'f32

proc benchmark*(): uint64 {.exportc: "benchmark", cdecl.} =
  glorp_heap_reset()
  g_ws.cur_m = 0

  var digest = 14695981039346656037'u64
  let prime_lengths = [441, 997, 1531, 1999]

  for idx, n in prime_lengths:
    synthFormantFrame(n, uint32(idx))

    # Forward prime-length Bluestein DFT
    bluesteinDft(g_ws, g_in_re, g_in_im, g_spec_re, g_spec_im, n, false)

    let spec_e_q = czt_hinted_energy_q(
      cast[uint32](addr g_spec_re[0]),
      cast[uint32](addr g_spec_im[0]),
      cint(n)
    )
    digest = mix64(digest, cast[uint64](spec_e_q))

    # Inverse prime-length Bluestein DFT & check round-trip reconstruction
    bluesteinDft(g_ws, g_spec_re, g_spec_im, g_rec_re, g_rec_im, n, true)

    var err_sum = 0.0'f32
    for i in 0 ..< n:
      let dr = g_rec_re[i] - g_in_re[i]
      let di = g_rec_im[i] - g_in_im[i]
      err_sum += dr * dr + di * di
    if err_sum > 1.0'f32:
      return 0xDEAD0000'u64 or uint64(n)

    let h_spec = XXH64(addr g_spec_re[0], csize_t(n * sizeof(float32)), uint64(n))
    digest = mix64(digest, h_spec)

    # Off-grid Chirp-Z contour zoom across [650 Hz .. 1350 Hz] with 256 sub-bins
    bluesteinZoomCzt(g_ws, g_in_re, g_in_im, g_spec_re, g_spec_im, n, 256, 650.0'f32, 2.75'f32, 44100.0'f32)
    let h_zoom = XXH64(addr g_spec_re[0], csize_t(256 * sizeof(float32)), uint64(idx + 100))
    digest = mix64(digest, h_zoom)

  return digest
