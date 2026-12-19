import xy_lattice

proc glorpHeapReset() {.importc: "glorp_heap_reset", cdecl.}
proc xyXxh64(data: pointer, length: csize_t, seed: uint64): uint64 {.importc: "xy_xxh64", cdecl.}
proc xyTrap() {.importc: "xy_trap", cdecl, noreturn.}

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

  # Scan across the 2D XY BKT transition (beta_BKT ~ 1.1199) on a 24x24 lattice
  const Betas = [0.68, 0.88, 1.04, 1.16, 1.32]
  const L = 24
  var acc = 0x9E3779B97F4A7C15'u64
  var prevVortexDensity = 1.0

  for idx, beta in Betas:
    let sim = runBktSimulation(L, beta, thermSweeps = 18, measSweeps = 24, seed = 0x424B5400'u64 + uint64(idx) * 0x9E37'u64)
    let o = sim.obs

    # Verify topological neutrality (total vortex charge == 0 on periodic torus)
    if o.posVortices != o.negVortices:
      xyTrap()
    # Vortex-antivortex density decreases monotonically as temperature drops (beta increases)
    if idx > 0 and o.vortexDensity > prevVortexDensity + 0.01:
      xyTrap()
    prevVortexDensity = o.vortexDensity

    acc = mix64(acc, uint64(idx))
    acc = mix64(acc, quantizeF64(o.energyPerSpin, 10000.0))
    acc = mix64(acc, quantizeF64(o.magPerSpin, 10000.0))
    acc = mix64(acc, quantizeF64(o.helicityModulus, 10000.0))
    acc = mix64(acc, quantizeF64(o.vortexDensity, 100000.0))
    acc = mix64(acc, o.posVortices)
    acc = mix64(acc, o.wolffAccepted)

    # Quantize final spin field into i32 milliradians before hashing so cross-engine
    # transcendental rounding stays identical between V8 and Wasmtime.
    var qAngles = newSeq[int32](sim.finalTheta.len)
    for k, a in sim.finalTheta:
      let scaled = a * 1024.0
      qAngles[k] = if scaled >= 0.0: int32(scaled + 0.5) else: int32(scaled - 0.5)
    let hField = xyXxh64(addr qAngles[0], csize_t(qAngles.len * sizeof(int32)), acc)
    acc = mix64(acc, hField)

  acc
