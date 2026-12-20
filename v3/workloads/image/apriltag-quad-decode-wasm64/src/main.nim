import tag36h11
import union_find
import quad_fit
import homography

proc april_decimate2x_simd*(src: ptr uint8; dst: ptr uint8; w, h: int32) {.importc, cdecl.}
proc april_adaptive_thresh_simd*(gray: ptr uint8; output: ptr uint8; w, h: int32) {.importc, cdecl.}
proc april_simd_digest*(data: ptr uint8; len: csize_t; seed: uint32): uint64 {.importc, cdecl.}

var
  gCanvas: array[ImgW * ImgH, uint8]
  gDecim: array[DecW * DecH, uint8]
  gThresh: array[DecW * DecH, uint8]
  gUf: UnionFind
  gClusters: ClusterSet

proc mix64(h, v: uint64): uint64 {.inline.} =
  result = (h xor v) * 1099511628211'u64

proc runScene(placements: openArray[TagPlacement]; seed: uint32): uint64 =
  renderTagScene(gCanvas, placements, seed)
  april_decimate2x_simd(addr gCanvas[0], addr gDecim[0], int32(ImgW), int32(ImgH))
  april_adaptive_thresh_simd(addr gDecim[0], addr gThresh[0], int32(DecW), int32(DecH))

  connectedComponents(gThresh, gUf)
  extractGradientClusters(gDecim, gThresh, gUf, gClusters)

  var detections: array[16, TagDetection]
  var numDet: int32 = 0

  for c in 0 ..< gClusters.numClusters:
    let q = fitQuadFromCluster(gClusters, c)
    if not q.valid: continue
    let det = sampleAndDecodeQuad(gCanvas, q)
    if det.tagId >= 0:
      var dup = false
      for d in 0 ..< numDet:
        if detections[d].tagId == det.tagId:
          dup = true
          break
      if not dup and numDet < 16:
        detections[numDet] = det
        numDet += 1'i32

  # Sort detections deterministically by tagId
  for i in 1 ..< numDet:
    let key = detections[i]
    var j = i - 1
    while j >= 0 and detections[j].tagId > key.tagId:
      detections[j + 1] = detections[j]
      j -= 1
    detections[j + 1] = key

  if numDet == 0:
    return 0'u64

  var h = 0xCBF29CE484222325'u64
  h = mix64(h, uint64(gClusters.numClusters))
  h = mix64(h, uint64(numDet))
  for i in 0 ..< numDet:
    let d = detections[i]
    h = mix64(h, uint64(d.tagId))
    h = mix64(h, uint64(d.hamming))
    h = mix64(h, uint64(d.rotation))
    h = mix64(h, uint64(int32(d.cx * 16.0'f32)))
    h = mix64(h, uint64(int32(d.cy * 16.0'f32)))

  h = mix64(h, april_simd_digest(addr gDecim[0], csize_t(DecW * DecH), seed))
  h = mix64(h, april_simd_digest(addr gThresh[0], csize_t(DecW * DecH), seed xor 0xA5A5'u32))
  result = h

proc benchmark*(): uint64 {.exportc, cdecl.} =
  let scene1 = [
    TagPlacement(tagId: 3'i32, cx: 40.0'f32, cy: 40.0'f32, halfSize: 22.0'f32,
                 cosA: 0.996'f32, sinA: 0.087'f32, skewX: 0.05'f32, skewY: -0.03'f32, flipBit: 14'i32),
    TagPlacement(tagId: 11'i32, cx: 115.0'f32, cy: 44.0'f32, halfSize: 20.0'f32,
                 cosA: 0.0'f32, sinA: 1.0'f32, skewX: -0.04'f32, skewY: 0.04'f32, flipBit: -1'i32),
    TagPlacement(tagId: 19'i32, cx: 78.0'f32, cy: 90.0'f32, halfSize: 20.0'f32,
                 cosA: -0.966'f32, sinA: 0.259'f32, skewX: 0.02'f32, skewY: 0.05'f32, flipBit: 27'i32)
  ]
  let scene2 = [
    TagPlacement(tagId: 0'i32, cx: 42.0'f32, cy: 60.0'f32, halfSize: 24.0'f32,
                 cosA: 0.866'f32, sinA: -0.500'f32, skewX: 0.06'f32, skewY: 0.02'f32, flipBit: 5'i32),
    TagPlacement(tagId: 22'i32, cx: 118.0'f32, cy: 62.0'f32, halfSize: 22.0'f32,
                 cosA: -0.707'f32, sinA: -0.707'f32, skewX: -0.05'f32, skewY: -0.03'f32, flipBit: 31'i32)
  ]

  var total = 0x9E3779B97F4A7C15'u64
  let r1 = runScene(scene1, 0x3611CAFE'u32)
  let r2 = runScene(scene2, 0xBEEF3611'u32)
  if r1 == 0'u64 or r2 == 0'u64:
    return 0xDEAD0001'u64
  total = mix64(total, r1)
  total = mix64(total, r2)
  result = total
