{.compile: "../../../../shared/wasm_shim/glorp_shim.c".}
{.compile: "../../../../shared/wasm_shim/glorp_math_fmt.c".}

proc sinf*(x: float32): float32 {.importc, header: "<math.h>".}
proc cosf*(x: float32): float32 {.importc, header: "<math.h>".}
proc sqrtf*(x: float32): float32 {.importc, header: "<math.h>".}
proc fabsf*(x: float32): float32 {.importc, header: "<math.h>".}
proc expf*(x: float32): float32 {.importc, header: "<math.h>".}

proc czt_cmul_batch_relaxed*(a_re, a_im, b_re, b_im: ptr float32, m: cint) {.importc, cdecl.}
proc czt_fft_stages_tail*(re, im, tw_cos, tw_sin: ptr float32, n: cint) {.importc, cdecl.}
proc czt_hinted_energy_q*(re_ptr, im_ptr: uint32, n: cint): int64 {.importc, cdecl.}

const
  MAX_M* = 4096
  PI32* = 3.14159265358979323846'f32

type
  CztScratch* = object
    a_re*: array[MAX_M, float32]
    a_im*: array[MAX_M, float32]
    b_re*: array[MAX_M, float32]
    b_im*: array[MAX_M, float32]
    w_re*: array[MAX_M, float32]
    w_im*: array[MAX_M, float32]
    tw_cos*: array[MAX_M div 2, float32]
    tw_sin*: array[MAX_M div 2, float32]
    bitrev*: array[MAX_M, uint16]
    cur_m*: int

proc nextPow2*(v: int): int =
  var m = 1
  while m < v:
    m = m shl 1
  m

proc initRadix2*(ws: var CztScratch, m: int) =
  if ws.cur_m == m:
    return
  ws.cur_m = m
  var log2m = 0
  var t = m
  while t > 1:
    inc log2m
    t = t shr 1

  for i in 0 ..< m:
    var x = i
    var r = 0
    for b in 0 ..< log2m:
      r = (r shl 1) or (x and 1)
      x = x shr 1
    ws.bitrev[i] = uint16(r)

  let half = m shr 1
  for k in 0 ..< half:
    let ang = -(2.0'f32 * PI32 * float32(k)) / float32(m)
    ws.tw_cos[k] = cosf(ang)
    ws.tw_sin[k] = sinf(ang)

proc fftRadix2*(ws: var CztScratch, re, im: ptr array[MAX_M, float32], m: int, inverse: bool) =
  initRadix2(ws, m)
  if inverse:
    for i in 0 ..< m:
      im[i] = -im[i]

  for i in 0 ..< m:
    let j = int(ws.bitrev[i])
    if i < j:
      let tr = re[i]
      let ti = im[i]
      re[i] = re[j]
      im[i] = im[j]
      re[j] = tr
      im[j] = ti

  czt_fft_stages_tail(addr re[0], addr im[0], addr ws.tw_cos[0], addr ws.tw_sin[0], cint(m))

  if inverse:
    let inv_m = 1.0'f32 / float32(m)
    for i in 0 ..< m:
      re[i] = re[i] * inv_m
      im[i] = -im[i] * inv_m

proc bluesteinDft*(
  ws: var CztScratch,
  in_re, in_im: openArray[float32],
  out_re, out_im: var openArray[float32],
  n: int,
  inverse: bool
) =
  let m = nextPow2(2 * n - 1)
  let sgn = if inverse: 1.0'f32 else: -1.0'f32

  for i in 0 ..< m:
    ws.a_re[i] = 0.0'f32
    ws.a_im[i] = 0.0'f32
    ws.b_re[i] = 0.0'f32
    ws.b_im[i] = 0.0'f32

  for k in 0 ..< n:
    let k2 = (uint64(k) * uint64(k)) mod uint64(2 * n)
    let ang = sgn * PI32 * float32(k2) / float32(n)
    let c = cosf(ang)
    let s = sinf(ang)
    ws.w_re[k] = c
    ws.w_im[k] = s

    # a[k] = x[k] * w[k]
    let xr = in_re[k]
    let xi = in_im[k]
    ws.a_re[k] = xr * c - xi * s
    ws.a_im[k] = xr * s + xi * c

    # h[k] = conj(w[k]) wrapped symmetrically into b[k] and b[m-k]
    if k == 0:
      ws.b_re[0] = c
      ws.b_im[0] = -s
    else:
      ws.b_re[k] = c
      ws.b_im[k] = -s
      ws.b_re[m - k] = c
      ws.b_im[m - k] = -s

  fftRadix2(ws, addr ws.a_re, addr ws.a_im, m, false)
  fftRadix2(ws, addr ws.b_re, addr ws.b_im, m, false)

  # Pointwise complex product via Wasm 3.0 relaxed-simd
  czt_cmul_batch_relaxed(addr ws.a_re[0], addr ws.a_im[0], addr ws.b_re[0], addr ws.b_im[0], cint(m))

  fftRadix2(ws, addr ws.a_re, addr ws.a_im, m, true)

  let norm = if inverse: (1.0'f32 / float32(n)) else: 1.0'f32
  for k in 0 ..< n:
    let cr = ws.a_re[k]
    let ci = ws.a_im[k]
    let wr = ws.w_re[k]
    let wi = ws.w_im[k]
    out_re[k] = (cr * wr - ci * wi) * norm
    out_im[k] = (cr * wi + ci * wr) * norm

proc bluesteinZoomCzt*(
  ws: var CztScratch,
  in_re, in_im: openArray[float32],
  out_re, out_im: var openArray[float32],
  n: int, k_out: int,
  f_start_hz, f_step_hz, fs_hz: float32
) =
  let m = nextPow2(n + k_out - 1)
  let theta0 = 2.0'f32 * PI32 * f_start_hz / fs_hz
  let dtheta = 2.0'f32 * PI32 * f_step_hz / fs_hz

  for i in 0 ..< m:
    ws.a_re[i] = 0.0'f32
    ws.a_im[i] = 0.0'f32
    ws.b_re[i] = 0.0'f32
    ws.b_im[i] = 0.0'f32

  for idx in 0 ..< n:
    let ang_a = -theta0 * float32(idx)
    let ang_w = -0.5'f32 * dtheta * float32(idx) * float32(idx)
    let tot = ang_a + ang_w
    let cr = cosf(tot)
    let ci = sinf(tot)
    let xr = in_re[idx]
    let xi = in_im[idx]
    ws.a_re[idx] = xr * cr - xi * ci
    ws.a_im[idx] = xr * ci + xi * cr

  let max_k = if n > k_out: n else: k_out
  for idx in 0 ..< max_k:
    let ang_p = 0.5'f32 * dtheta * float32(idx) * float32(idx)
    let pr = cosf(ang_p)
    let pi = sinf(ang_p)
    if idx < k_out:
      ws.b_re[idx] = pr
      ws.b_im[idx] = pi
    if idx > 0 and idx < n:
      ws.b_re[m - idx] = pr
      ws.b_im[m - idx] = pi

  fftRadix2(ws, addr ws.a_re, addr ws.a_im, m, false)
  fftRadix2(ws, addr ws.b_re, addr ws.b_im, m, false)
  czt_cmul_batch_relaxed(addr ws.a_re[0], addr ws.a_im[0], addr ws.b_re[0], addr ws.b_im[0], cint(m))
  fftRadix2(ws, addr ws.a_re, addr ws.a_im, m, true)

  for k in 0 ..< k_out:
    let ang_out = -0.5'f32 * dtheta * float32(k) * float32(k)
    let wr = cosf(ang_out)
    let wi = sinf(ang_out)
    let cr = ws.a_re[k]
    let ci = ws.a_im[k]
    out_re[k] = cr * wr - ci * wi
    out_im[k] = cr * wi + ci * wr
