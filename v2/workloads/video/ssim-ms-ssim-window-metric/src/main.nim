import types
import scene_gen
import ssim_core

var
  gGauss11: array[GaussTaps, float32]
  gRefFrame: YuvFrame
  gDistFrame: YuvFrame
  gPyrRef: PyramidBuffers
  gPyrDist: PyramidBuffers
  gScratch: SsimScratch

proc fnv1aMix(h, v: uint64): uint64 {.inline.} =
  var acc = h
  for shift in [0'u32, 8'u32, 16'u32, 24'u32, 32'u32, 40'u32, 48'u32, 56'u32]:
    acc = (acc xor ((v shr shift) and 0xFF'u64)) * 1099511628211'u64
  result = acc

proc quantMix(h: uint64; v: float64; scale: float64): uint64 {.inline.} =
  let q = int64(v * scale + (if v >= 0.0'f64: 0.5'f64 else: -0.5'f64))
  result = fnv1aMix(h, cast[uint64](q))

proc benchmark*(): uint64 {.exportc, cdecl.} =
  initGauss11(gGauss11)

  var digest = 14695981039346656037'u64

  const distortions: array[6, DistortionKind] = [
    dkIdentity,
    dkBlockyQuant,
    dkGaussianBlur,
    dkContrastDrift,
    dkAdditiveNoise,
    dkSevereArtifact
  ]

  for frameIdx in 0'i32 ..< 2'i32:
    let frameSeed = 0x243F6A8885A308D3'u64 xor (uint64(frameIdx + 1) * 0x9E3779B97F4A7C15'u64)
    synthesizeYuvFrame(gRefFrame, frameIdx, frameSeed)

    var identityMs = 0.0'f64
    var mildMs = 0.0'f64
    var severeMs = 0.0'f64

    for dIdx in 0 ..< distortions.len:
      let kind = distortions[dIdx]
      applyDistortion(gRefFrame, gDistFrame, kind, frameSeed xor uint64(dIdx * 0x10001 + 7))

      let rep = computeMsSsimYuv(gRefFrame, gDistFrame, gGauss11, gPyrRef, gPyrDist, gScratch)

      # Perceptual sanity checks:
      if kind == dkIdentity:
        identityMs = rep.msSsimY
        if rep.singleScaleSsim < 0.9999'f64 or rep.msSsimY < 0.9999'f64:
          return 0xDEAD0001'u64
      elif kind == dkGaussianBlur:
        mildMs = rep.msSsimY
      elif kind == dkSevereArtifact:
        severeMs = rep.msSsimY

      if rep.msSsimY < 0.0'f64 or rep.msSsimY > 1.0001'f64:
        return 0xDEAD0002'u64

      digest = quantMix(digest, rep.singleScaleSsim, 1.0e7'f64)
      digest = quantMix(digest, rep.msSsimY, 1.0e7'f64)
      digest = quantMix(digest, rep.ssimCb, 1.0e7'f64)
      digest = quantMix(digest, rep.ssimCr, 1.0e7'f64)
      digest = quantMix(digest, rep.compositeYuv, 1.0e7'f64)
      digest = quantMix(digest, rep.worst5PctY, 1.0e7'f64)

      for s in 0 ..< NumScales:
        digest = quantMix(digest, rep.scales[s].meanL, 1.0e6'f64)
        digest = quantMix(digest, rep.scales[s].meanCS, 1.0e6'f64)
        digest = quantMix(digest, rep.scales[s].minSsim, 1.0e6'f64)
      for b in 0 ..< HistBins:
        digest = fnv1aMix(digest, uint64(rep.scales[0].hist[b]))

    # Verify perceptual monotonicity: identity > mild blur > severe artifacts
    if not (identityMs > mildMs and mildMs > severeMs):
      return 0xDEAD0003'u64

  result = digest
