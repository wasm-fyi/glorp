{.push checks: off.}

import math_dsp

const
  N_FFT* = 1024
  LOG2_FFT* = 10
  N_BINS* = (N_FFT div 2) + 1

type
  FftPlan* = object
    bitrev*: array[N_FFT, uint16]
    twRe*: array[N_FFT div 2, float32]
    twIm*: array[N_FFT div 2, float32]

proc initFftPlan*(p: var FftPlan) =
  for i in 0 ..< N_FFT:
    var rev = 0
    var x = i
    for _ in 0 ..< LOG2_FFT:
      rev = (rev shl 1) or (x and 1)
      x = x shr 1
    p.bitrev[i] = uint16(rev)

  for k in 0 ..< (N_FFT div 2):
    let ang = -TAU_F32 * float32(k) / float32(N_FFT)
    p.twRe[k] = cosf(ang)
    p.twIm[k] = sinf(ang)

proc fftComplex*(p: FftPlan, re, im: var array[N_FFT, float32], inverse: bool) =
  for i in 0 ..< N_FFT:
    let j = int(p.bitrev[i])
    if i < j:
      let tr = re[i]
      let ti = im[i]
      re[i] = re[j]
      im[i] = im[j]
      re[j] = tr
      im[j] = ti

  let imSign = if inverse: -1.0'f32 else: 1.0'f32
  var half = 1
  var stride = N_FFT shr 1
  while half < N_FFT:
    let step = half shl 1
    var base = 0
    while base < N_FFT:
      for k in 0 ..< half:
        let twIdx = k * stride
        let wr = p.twRe[twIdx]
        let wi = p.twIm[twIdx] * imSign
        let ar = re[base + k]
        let ai = im[base + k]
        let br = re[base + k + half]
        let bi = im[base + k + half]
        let tr = br * wr - bi * wi
        let ti = br * wi + bi * wr
        re[base + k] = ar + tr
        im[base + k] = ai + ti
        re[base + k + half] = ar - tr
        im[base + k + half] = ai - ti
      base += step
    half = step
    stride = stride shr 1

  if inverse:
    let invN = 1.0'f32 / float32(N_FFT)
    for i in 0 ..< N_FFT:
      re[i] *= invN
      im[i] *= invN
