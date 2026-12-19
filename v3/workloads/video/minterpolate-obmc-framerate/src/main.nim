import types, scene, obmc

proc glorp_heap_reset*() {.importc, cdecl.}
proc XXH64*(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}
proc obmc_dispatch_pair*(mode, pairIdx, tNum, tDen: int32): int32 {.importc, cdecl.}

proc mix64(h, v: uint64): uint64 {.inline.} =
  (h xor v) * 1099511628211'u64

proc benchmark*(): uint64 {.exportc: "benchmark", cdecl.} =
  glorp_heap_reset()
  g_ws.scene_cuts = 0
  g_ws.total_interp = 0

  initObmcWindow(g_ws)
  synthesizeVideoSequence(g_ws)

  var digest = 14695981039346656037'u64

  for pair in 0 ..< (NumSrcFrames - 1):
    # 3x frame-rate conversion: synthesize t = 1/3, t = 1/2 (mid check), and t = 2/3
    let r1 = obmc_dispatch_pair(1'i32, int32(pair), 1'i32, 3'i32)
    let h1 = XXH64(unsafeAddr g_ws.out_frame[0], csize_t(FramePixels * sizeof(float32)), uint64(pair * 3 + 1))
    digest = mix64(digest, h1)
    digest = mix64(digest, cast[uint64](int64(r1)))

    let r2 = obmc_dispatch_pair(0'i32, int32(pair), 1'i32, 2'i32)
    let h2 = XXH64(unsafeAddr g_ws.out_frame[0], csize_t(FramePixels * sizeof(float32)), uint64(pair * 3 + 2))
    digest = mix64(digest, h2)
    digest = mix64(digest, cast[uint64](int64(r2)))

    let r3 = obmc_dispatch_pair(1'i32, int32(pair), 2'i32, 3'i32)
    let h3 = XXH64(unsafeAddr g_ws.out_frame[0], csize_t(FramePixels * sizeof(float32)), uint64(pair * 3 + 3))
    digest = mix64(digest, h3)
    digest = mix64(digest, cast[uint64](int64(r3)))

    # Fold motion field statistics
    let hMv = XXH64(unsafeAddr g_ws.mv_fwd[0], csize_t(NumBlocks * sizeof(MotionVec)), uint64(pair + 100))
    digest = mix64(digest, hMv)

  digest = mix64(digest, uint64(g_ws.scene_cuts))
  digest = mix64(digest, uint64(g_ws.total_interp))
  digest
