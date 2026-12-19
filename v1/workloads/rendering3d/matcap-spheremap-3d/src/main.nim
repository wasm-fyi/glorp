import std/math
import matcap

proc glorp_heap_reset() {.importc.}

proc fnv64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc runMatcapWorkload(): uint64 =
  let mcClay = buildMatcap(mpClay)
  let mcMetal = buildMatcap(mpBrushedMetal)

  var verts: seq[Vertex]
  var indices: seq[uint32]
  buildSculptedTorus(verts, indices)

  var rgba = newSeq[uint32](FbW * FbH)
  var zbuf = newSeq[float32](FbW * FbH)

  let eye = v3(1.85'f32, 1.55'f32, 2.35'f32)
  let view = mat4LookAt(eye, v3(0.0'f32, 0.0'f32, 0.0'f32), v3(0.0'f32, 1.0'f32, 0.0'f32))
  let proj = mat4Perspective(45.0'f32 * float32(PI) / 180.0'f32, 1.0'f32, 0.2'f32, 20.0'f32)
  let vp = mat4Mul(proj, view)

  var h = 14695981039346656037'u64
  h = fnv64(h, uint64(len(verts)))
  h = fnv64(h, uint64(len(indices)))

  renderMatcapFrame(verts, indices, mcClay, mpClay, view, vp, rgba, zbuf)
  for px in rgba:
    h = fnv64(h, uint64(px))

  renderMatcapFrame(verts, indices, mcMetal, mpBrushedMetal, view, vp, rgba, zbuf)
  for px in rgba:
    h = fnv64(h, uint64(px))

  h

proc benchmark(): uint64 {.exportc.} =
  glorp_heap_reset()
  runMatcapWorkload()
