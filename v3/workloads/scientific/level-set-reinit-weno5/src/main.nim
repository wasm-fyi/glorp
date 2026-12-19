import levelset_shapes
import reinit

proc glorpHeapReset() {.importc: "glorp_heap_reset", cdecl.}
proc wenoXxh64(data: pointer, length: csize_t, seed: uint64): uint64 {.importc: "weno_xxh64", cdecl.}
proc wenoTrap() {.importc: "weno_trap", cdecl, noreturn.}

proc mix64(h: uint64, x: uint64): uint64 {.inline.} =
  var z = h xor x
  z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9'u64
  z = (z xor (z shr 27)) * 0x94D049BB133111EB'u64
  z xor (z shr 31)

proc quantizeF64(v: float64, scale: float64): uint64 {.inline.} =
  let s = v * scale
  if s >= 0.0: uint64(int64(s + 0.5)) else: cast[uint64](int64(s - 0.5))

proc benchmark*(): uint64 {.exportc.} =
  glorpHeapReset()

  let cases = [
    (48, 48, skZalesakSlot, 28),
    (64, 64, skStarPetal, 28),
    (48, 48, skTwinEllipses, 28),
  ]

  var acc = 0x9E3779B97F4A7C15'u64
  for idx, c in cases:
    let res = reinitializeWeno5Rk3(c[0], c[1], c[2], c[3])

    # Narrow-band eikonal error ||grad(phi)| - 1| MUST decrease substantially
    if not (res.eikonalAfter < res.eikonalBefore * 0.5):
      wenoTrap()

    acc = mix64(acc, uint64(idx))
    acc = mix64(acc, quantizeF64(res.eikonalBefore, 10000.0))
    acc = mix64(acc, quantizeF64(res.eikonalAfter, 100000.0))
    acc = mix64(acc, quantizeF64(res.areaBefore, 100000.0))
    acc = mix64(acc, quantizeF64(res.areaAfter, 100000.0))
    acc = mix64(acc, quantizeF64(res.minAfter, 10000.0))
    acc = mix64(acc, quantizeF64(res.maxAfter, 10000.0))

    let n = res.finalGrid.nx * res.finalGrid.ny
    var qField = newSeq[int32](n)
    var k = 0
    for iy in 0 ..< res.finalGrid.ny:
      let rowG = (iy + res.finalGrid.pad) * res.finalGrid.stride + res.finalGrid.pad
      for ix in 0 ..< res.finalGrid.nx:
        let s = res.finalGrid.phi[rowG + ix] * 10000.0
        qField[k] = if s >= 0.0: int32(s + 0.5) else: int32(s - 0.5)
        inc k
    let hGrid = wenoXxh64(addr qField[0], csize_t(n * sizeof(int32)), acc)
    acc = mix64(acc, hGrid)

  acc
