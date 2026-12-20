import types
import pyramid

proc glorpPow(x, y: float64): float64 {.importc: "pow", cdecl.}

proc ssim_products_simd*(
  x, y, xx, yy, xy: ptr float32;
  count: int32
) {.importc, cdecl.}

proc ssim_gauss11_horiz_simd*(
  src, dst: ptr float32;
  w, h: int32;
  k11: ptr float32
) {.importc, cdecl.}

proc ssim_gauss11_vert_and_map_simd*(
  hx, hy, hxx, hyy, hxy: ptr float32;
  w, h: int32;
  k11: ptr float32;
  c1, c2: float32;
  ssim_map: ptr float32;
  out_sums: ptr float64
) {.importc, cdecl.}

type
  SsimScratch* = object
    xx*: array[FramePixels, float32]
    yy*: array[FramePixels, float32]
    xy*: array[FramePixels, float32]
    hx*: array[FramePixels, float32]
    hy*: array[FramePixels, float32]
    hxx*: array[FramePixels, float32]
    hyy*: array[FramePixels, float32]
    hxy*: array[FramePixels, float32]
    ssimMap*: array[FramePixels, float32]

proc computePlaneSsim*(
  pX, pY: ptr float32;
  w, h: int32;
  k11: var array[GaussTaps, float32];
  scratch: var SsimScratch;
  computePooling: bool
): ScaleStats =
  let count = w * h

  # 1. Compute X^2, Y^2, X*Y planes via SIMD128
  ssim_products_simd(pX, pY, addr scratch.xx[0], addr scratch.yy[0], addr scratch.xy[0], count)

  # 2. Separable 11-tap horizontal Gaussian pass across all 5 planes
  ssim_gauss11_horiz_simd(pX, addr scratch.hx[0], w, h, addr k11[0])
  ssim_gauss11_horiz_simd(pY, addr scratch.hy[0], w, h, addr k11[0])
  ssim_gauss11_horiz_simd(addr scratch.xx[0], addr scratch.hxx[0], w, h, addr k11[0])
  ssim_gauss11_horiz_simd(addr scratch.yy[0], addr scratch.hyy[0], w, h, addr k11[0])
  ssim_gauss11_horiz_simd(addr scratch.xy[0], addr scratch.hxy[0], w, h, addr k11[0])

  # 3. Fused 11-tap vertical Gaussian pass + covariance + L/CS/SSIM map in SIMD128
  var sums: array[3, float64]
  ssim_gauss11_vert_and_map_simd(
    addr scratch.hx[0], addr scratch.hy[0],
    addr scratch.hxx[0], addr scratch.hyy[0], addr scratch.hxy[0],
    w, h, addr k11[0], SsimC1, SsimC2,
    addr scratch.ssimMap[0], addr sums[0]
  )

  let invN = 1.0'f64 / float64(count)
  result.meanL = sums[0] * invN
  result.meanCS = sums[1] * invN
  result.meanSsim = sums[2] * invN

  # 4. Spatial histogram & worst-5% perceptual pooling
  var minV = 1.0'f64
  for b in 0 ..< HistBins:
    result.hist[b] = 0'u32

  for i in 0 ..< count:
    let v = float64(scratch.ssimMap[i])
    if v < minV: minV = v
    var bin = int32(v * float64(HistBins))
    if bin < 0: bin = 0
    elif bin >= HistBins: bin = HistBins - 1
    result.hist[bin] += 1'u32

  result.minSsim = minV

  if computePooling:
    # Approximate worst-5% spatial average directly from 32-bin histogram + exact tail scan
    let targetCount = count div 20 # 5% worst pixels
    var accum = 0'i32
    var threshBin = 0'i32
    while threshBin < HistBins and accum < targetCount:
      accum += int32(result.hist[threshBin])
      threshBin += 1'i32
    let threshVal = float64(threshBin) / float64(HistBins)
    var worstSum = 0.0'f64
    var worstCnt = 0'i32
    for i in 0 ..< count:
      let v = float64(scratch.ssimMap[i])
      if v <= threshVal:
        worstSum += v
        worstCnt += 1'i32
    if worstCnt > 0:
      result.worst5Pct = worstSum / float64(worstCnt)
    else:
      result.worst5Pct = result.meanSsim
  else:
    result.worst5Pct = result.meanSsim

proc clampPos(v: float64): float64 {.inline.} =
  if v < 1.0e-6'f64: return 1.0e-6'f64
  if v > 1.0'f64: return 1.0'f64
  result = v

proc computeMsSsimYuv*(
  refFrame, distFrame: var YuvFrame;
  k11: var array[GaussTaps, float32];
  pyrRef, pyrDist: var PyramidBuffers;
  scratch: var SsimScratch
): MsSsimReport =
  # Build 5-scale dyadic pyramids for Y plane (256 -> 128 -> 64 -> 32 -> 16)
  buildPyramid(pyrRef, addr refFrame.y[0], FrameW, FrameH)
  buildPyramid(pyrDist, addr distFrame.y[0], FrameW, FrameH)

  var msProd = 1.0'f64
  for s in 0 ..< NumScales:
    let off = pyrRef.offsets[s]
    let w = pyrRef.widths[s]
    let h = pyrRef.heights[s]
    let st = computePlaneSsim(
      addr pyrRef.data[off], addr pyrDist.data[off],
      w, h, k11, scratch, s == 0
    )
    result.scales[s] = st
    let csClamped = clampPos(st.meanCS)
    msProd *= glorpPow(csClamped, MsSsimBeta[s])
    if s == NumScales - 1:
      let lClamped = clampPos(st.meanL)
      msProd *= glorpPow(lClamped, MsSsimAlpha5)

  result.singleScaleSsim = result.scales[0].meanSsim
  result.worst5PctY = result.scales[0].worst5Pct
  result.msSsimY = msProd

  # Compute 11x11 Gaussian SSIM on Cb and Cr chroma planes (128x128)
  let cbStats = computePlaneSsim(
    addr refFrame.cb[0], addr distFrame.cb[0],
    ChromaW, ChromaH, k11, scratch, false
  )
  let crStats = computePlaneSsim(
    addr refFrame.cr[0], addr distFrame.cr[0],
    ChromaW, ChromaH, k11, scratch, false
  )
  result.ssimCb = cbStats.meanSsim
  result.ssimCr = crStats.meanSsim
  result.compositeYuv = 0.8'f64 * result.msSsimY + 0.1'f64 * result.ssimCb + 0.1'f64 * result.ssimCr
