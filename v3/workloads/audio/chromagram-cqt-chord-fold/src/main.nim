{.push checks: off.}
import cqt_chroma

proc glorp_heap_reset*() {.importc, cdecl.}
proc XXH64*(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}

var g_eng: ChromaEngine

proc mix64(h, v: uint64): uint64 =
  (h xor v) * 1099511628211'u64

proc benchmark*(): uint64 {.exportc: "benchmark", cdecl.} =
  glorp_heap_reset()
  runChromagramAndChords(g_eng)

  var h = XXH64(addr g_eng.chroma_frames[0], csize_t(sizeof(g_eng.chroma_frames)), 0xC072026'u64)
  h = mix64(h, XXH64(addr g_eng.decoded_chords[0], csize_t(sizeof(g_eng.decoded_chords)), 42'u64))
  h = mix64(h, uint64(int64(g_eng.tuning_cents * 100.0'f32)))
  return h
