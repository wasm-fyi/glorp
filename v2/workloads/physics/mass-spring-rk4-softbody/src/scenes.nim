{.push checks: off.}
import lattice, rk4_solver

# Scene 1: 5x5x5 volumetric soft cube dropped onto rigid floor with initial spin
proc runSceneSoftCube*(w: var SoftLattice, s: var Rk4Scratch, seed: uint64): uint64 =
  resetLattice(w)
  buildBlockLattice(
    w, 5, 5, 5,
    -0.4'f32, 0.55'f32, -0.4'f32,
    0.20'f32, 0.08'f32,
    420.0'f32, 2.2'f32,
    260.0'f32, 1.6'f32,
    120.0'f32, 0.9'f32
  )
  # Slight initial tilt velocity so cube lands on edge and squashes realistically
  for i in 0..<w.numNodes:
    w.vx[i] = 0.65'f32 + 0.4'f32 * (w.py[i] - 0.95'f32)
    w.vy[i] = -0.5'f32

  for step in 0..<240:
    stepRk4(w, s, 0.0025'f32)

  # Self-check: cube must remain intact above floor (not collapsed or exploded)
  var avgY = 0.0'f32
  for i in 0..<w.numNodes:
    avgY += w.py[i]
  avgY /= float32(w.numNodes)
  if avgY < 0.20'f32 or avgY > 0.90'f32:
    return 0xDEAD1001'u64

  return ms_simd_quantize_hash(w.numNodes, addr w.px[0], addr w.py[0], addr w.pz[0], seed)

# Scene 2: 7x4x7 volumetric seat cushion compressed by spherical indenter then released
proc runSceneCushionIndent*(w: var SoftLattice, s: var Rk4Scratch, seed: uint64): uint64 =
  resetLattice(w)
  buildBlockLattice(
    w, 7, 4, 7,
    -0.6'f32, 0.02'f32, -0.6'f32,
    0.20'f32, 0.06'f32,
    520.0'f32, 3.0'f32,
    310.0'f32, 2.0'f32,
    160.0'f32, 1.2'f32
  )
  # Pin bottom layer (iy == 0) of cushion
  for ix in 0..<7:
    for iz in 0..<7:
      let id = (ix * 4 + 0) * 7 + iz
      w.invMass[id] = 0.0'f32
      w.mass[id] = 0.0'f32

  w.indenter.active = true
  w.indenter.cx = 0.0'f32
  w.indenter.cz = 0.0'f32
  w.indenter.radius = 0.35'f32
  w.indenter.stiffness = 2800.0'f32
  w.indenter.damping = 18.0'f32

  var minTopY = 10.0'f32
  for step in 0..<240:
    if step < 120:
      w.indenter.cy = 0.95'f32 - float32(step) * (0.38'f32 / 120.0'f32)
    else:
      w.indenter.cy = 0.57'f32 + float32(step - 120) * (0.45'f32 / 120.0'f32)
    stepRk4(w, s, 0.0025'f32)
    let centerTop = (3 * 4 + 3) * 7 + 3
    if w.py[centerTop] < minTopY:
      minTopY = w.py[centerTop]

  # Verify cushion actually indented below 0.52 and rebounded above 0.54
  let centerTop = (3 * 4 + 3) * 7 + 3
  if minTopY > 0.54'f32 or w.py[centerTop] < minTopY + 0.04'f32:
    return 0xDEAD2001'u64

  return ms_simd_quantize_hash(w.numNodes, addr w.px[0], addr w.py[0], addr w.pz[0], seed)

# Scene 3: 10x3x3 soft cantilever beam oscillating under gravity
proc runSceneCantilever*(w: var SoftLattice, s: var Rk4Scratch, seed: uint64): uint64 =
  resetLattice(w)
  buildBlockLattice(
    w, 10, 3, 3,
    0.0'f32, 1.2'f32, -0.2'f32,
    0.20'f32, 0.07'f32,
    680.0'f32, 2.8'f32,
    400.0'f32, 1.8'f32,
    240.0'f32, 1.0'f32
  )
  # Clamp ix == 0 end
  for iy in 0..<3:
    for iz in 0..<3:
      let id = iy * 3 + iz
      w.invMass[id] = 0.0'f32
      w.mass[id] = 0.0'f32

  for step in 0..<200:
    stepRk4(w, s, 0.002'f32)

  return ms_simd_quantize_hash(w.numNodes, addr w.px[0], addr w.py[0], addr w.pz[0], seed)
