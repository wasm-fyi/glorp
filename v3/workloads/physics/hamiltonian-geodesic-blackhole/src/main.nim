import std/math
import lensing_grid

proc glorp_heap_reset() {.importc, cdecl.}
proc glorp_malloc(sz: csize_t): pointer {.importc, cdecl.}
proc XXH64(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}
proc kerrTrap*() {.exportc: "kerr_trap", cdecl, noreturn.} =
  {.emit: "__builtin_trap();".}

proc quantizeF64(v, scale: float64): uint64 {.inline.} =
  let s = clamp(v * scale, -1.0e15, 1.0e15)
  let r = if s >= 0.0: int64(s + 0.5) else: int64(s - 0.5)
  cast[uint64](r)

proc foldSummary(s: GridSummary, fluxArr: ptr UncheckedArray[float64], nPix: int32, seed: uint64): uint64 =
  if s.shadowPixels <= 0 or s.diskPixels <= 0 or s.escapedPixels <= 0:
    kerrTrap()
  var words: array[8, uint64]
  words[0] = uint64(s.shadowPixels)
  words[1] = uint64(s.diskPixels)
  words[2] = uint64(s.escapedPixels)
  words[3] = uint64(s.secondaryRingHits)
  words[4] = quantizeF64(s.totalFlux, 1.0e6)
  words[5] = quantizeF64(s.maxCarterDrift, 1.0e9)
  words[6] = quantizeF64(s.meanRedshift, 1.0e7)
  words[7] = quantizeF64(s.phiSum, 1.0e5)
  let hMeta = XXH64(addr words[0], csize_t(sizeof(words)), seed)
  let hPix = XXH64(fluxArr, csize_t(int(nPix) * sizeof(float64)), hMeta)
  hPix

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorp_heap_reset()
  const gridN = 28'i32
  const nPix = gridN * gridN
  let fluxBuf = cast[ptr UncheckedArray[float64]](glorp_malloc(csize_t(int(nPix) * sizeof(float64))))

  # 1. Near-extremal rotating Kerr black hole (a = 0.94 M, edge-on 78 deg inclination)
  let s1 = renderLensingGrid(gridN, 0.94, 78.0 * PI / 180.0, 28.0, fluxBuf)
  let h1 = foldSummary(s1, fluxBuf, nPix, 0x4B377001'u64)

  # 2. Moderate Kerr black hole (a = 0.55 M, 38 deg inclination, strong photon ring)
  let s2 = renderLensingGrid(gridN, 0.55, 38.0 * PI / 180.0, 28.0, fluxBuf)
  let h2 = foldSummary(s2, fluxBuf, nPix, 0x4B377002'u64)

  var pair = [h1, h2]
  XXH64(addr pair[0], csize_t(sizeof(pair)), 0xB1AC401E'u64)
