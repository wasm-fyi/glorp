import std/math
import shell_mesh, membrane_fem, hinge_bending

proc glorp_heap_reset() {.importc, cdecl.}
proc XXH64(input: pointer, length: csize_t, seed: uint64): uint64 {.importc, cdecl.}

proc shell_bank_reset() {.importc, cdecl.}
proc shell_bank_store_hinge(slot: int32, srcPtr: pointer) {.importc, cdecl.}
proc shell_bank_commit_step(eMem, eBend, eKin, maxZ: float64) {.importc, cdecl.}
proc shell_bank_digest(): uint64 {.importc, cdecl.}

proc shell_simd_integrate(
  posXyz, velXyz, frcXyz, mass: pointer,
  pinned: pointer, pinXyz: pointer,
  nVerts: int32, dt, damping, gravityZ: float64
) {.importc, cdecl.}

proc shell_kinetic_energy(velXyz, mass: pointer, nVerts: int32): float64 {.importc, cdecl.}

proc shellTrap*() {.exportc: "shell_trap", cdecl, noreturn.} =
  {.emit: "__builtin_trap();".}

proc quantizeF64(v, scale: float64): uint64 {.inline.} =
  let s = clamp(v * scale, -1.0e15, 1.0e15)
  let r = if s >= 0.0: int64(s + 0.5) else: int64(s - 0.5)
  cast[uint64](r)

proc runBucklingWrinkleScenario(): uint64 =
  ## Scenario 1: Thin aluminum/paper sheet compressed axially by 12% -> Euler buckling & transverse wrinkles
  let nx = 10'i32
  let ny = 7'i32
  let length = 1.2
  let width = 0.8
  let thickness = 0.004
  let youngs = 2800.0
  let nu = 0.32
  let lambdaMem = (youngs * thickness * nu) / (1.0 - nu * nu)
  let muMem = (youngs * thickness) / (2.0 * (1.0 + nu))
  let kBend = (youngs * thickness * thickness * thickness) / (12.0 * (1.0 - nu * nu)) * 85.0

  let mesh = buildSheetGrid(nx, ny, width, length, 0.003, 0.002, thickness, 2.7)
  for iy in 0 .. ny:
    let leftId = iy * (nx + 1) + 0
    let rightId = iy * (nx + 1) + nx
    mesh.pinned[leftId] = 1'u8
    mesh.pinned[rightId] = 1'u8

  for h in 0 ..< min(int(mesh.nHinges), 256):
    shell_bank_store_hinge(int32(h), addr mesh.hinges[h].restEdgeLen)

  let dt = 0.00045
  var eMemFinal = 0.0
  var eBendFinal = 0.0
  var eKinFinal = 0.0
  var maxWrinkleZ = 0.0

  for step in 0 ..< 90:
    let compFrac = 0.12 * min(1.0, float64(step + 1) / 60.0)
    for iy in 0 .. ny:
      let rightId = iy * (nx + 1) + nx
      mesh.pinTarget[rightId] = v3(
        mesh.restPos[rightId].x * (1.0 - compFrac),
        mesh.restPos[rightId].y,
        mesh.restPos[rightId].z
      )

    for i in 0 ..< int(mesh.nVerts):
      mesh.force[i] = v3(0.0, 0.0, 0.0)

    eMemFinal = accumulateMembraneForces(mesh, lambdaMem, muMem)
    eBendFinal = accumulateBendingForces(mesh, kBend)

    shell_simd_integrate(
      addr mesh.pos[0], addr mesh.vel[0], addr mesh.force[0], addr mesh.mass[0],
      addr mesh.pinned[0], addr mesh.pinTarget[0],
      mesh.nVerts, dt, 0.992, -0.5
    )

    eKinFinal = shell_kinetic_energy(addr mesh.vel[0], addr mesh.mass[0], mesh.nVerts)
    maxWrinkleZ = 0.0
    for i in 0 ..< int(mesh.nVerts):
      let az = abs(mesh.pos[i].z)
      if az > maxWrinkleZ: maxWrinkleZ = az

    if (step mod 5) == 0:
      shell_bank_commit_step(eMemFinal, eBendFinal, eKinFinal, maxWrinkleZ)

  if maxWrinkleZ <= 0.005 or eBendFinal <= 0.0:
    shellTrap()

  var words: array[6, uint64]
  words[0] = uint64(mesh.nVerts)
  words[1] = uint64(mesh.nHinges)
  words[2] = quantizeF64(eMemFinal, 1.0e5)
  words[3] = quantizeF64(eBendFinal, 1.0e5)
  words[4] = quantizeF64(eKinFinal, 1.0e5)
  words[5] = quantizeF64(maxWrinkleZ, 1.0e6)
  let hMeta = XXH64(addr words[0], csize_t(sizeof(words)), 0x54E11001'u64)
  XXH64(addr mesh.pos[0], csize_t(int(mesh.nVerts) * sizeof(Vec3)), hMeta)

proc runCurvedArmorSnapScenario(): uint64 =
  ## Scenario 2: Curved cylindrical thin armor shell under central transverse blast impulse (snap-buckling)
  let nx = 9'i32
  let ny = 6'i32
  let thickness = 0.006
  let youngs = 4200.0
  let nu = 0.30
  let lambdaMem = (youngs * thickness * nu) / (1.0 - nu * nu)
  let muMem = (youngs * thickness) / (2.0 * (1.0 + nu))
  let kBend = (youngs * thickness * thickness * thickness) / (12.0 * (1.0 - nu * nu)) * 60.0

  let mesh = buildSheetGrid(nx, ny, 0.75, 1.0, 0.085, 0.0, thickness, 3.2)
  for iy in 0 .. ny:
    mesh.pinned[iy * (nx + 1) + 0] = 1'u8
    mesh.pinned[iy * (nx + 1) + nx] = 1'u8

  let dt = 0.0004
  var eMemFinal = 0.0
  var eBendFinal = 0.0

  for step in 0 ..< 75:
    for i in 0 ..< int(mesh.nVerts):
      mesh.force[i] = v3(0.0, 0.0, 0.0)
    # Apply localized downward pressure impulse on central patch during first 40 steps
    if step < 40:
      for iy in 2 .. 4:
        for ix in 3 .. 6:
          let id = iy * (nx + 1) + ix
          mesh.force[id].z -= 4.2

    eMemFinal = accumulateMembraneForces(mesh, lambdaMem, muMem)
    eBendFinal = accumulateBendingForces(mesh, kBend)

    shell_simd_integrate(
      addr mesh.pos[0], addr mesh.vel[0], addr mesh.force[0], addr mesh.mass[0],
      addr mesh.pinned[0], addr mesh.pinTarget[0],
      mesh.nVerts, dt, 0.990, 0.0
    )

  let eKin = shell_kinetic_energy(addr mesh.vel[0], addr mesh.mass[0], mesh.nVerts)
  let midZ = mesh.pos[(ny div 2) * (nx + 1) + (nx div 2)].z
  shell_bank_commit_step(eMemFinal, eBendFinal, eKin, abs(midZ))

  var words: array[4, uint64]
  words[0] = quantizeF64(eMemFinal, 1.0e5)
  words[1] = quantizeF64(eBendFinal, 1.0e5)
  words[2] = quantizeF64(eKin, 1.0e5)
  words[3] = quantizeF64(midZ, 1.0e6)
  let hMeta = XXH64(addr words[0], csize_t(sizeof(words)), 0x54E11002'u64)
  XXH64(addr mesh.pos[0], csize_t(int(mesh.nVerts) * sizeof(Vec3)), hMeta)

proc benchmark*(): uint64 {.exportc, cdecl.} =
  glorp_heap_reset()
  shell_bank_reset()
  let h1 = runBucklingWrinkleScenario()
  let h2 = runCurvedArmorSnapScenario()
  let hBank = shell_bank_digest()
  var outArr = [h1, h2, hBank]
  XXH64(addr outArr[0], csize_t(sizeof(outArr)), 0x41BC40FF'u64)
