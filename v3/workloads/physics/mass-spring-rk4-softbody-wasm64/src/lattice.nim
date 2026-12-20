{.push checks: off.}

const
  MAX_NODES* = 256
  MAX_SPRINGS* = 4096

  SPRING_STRUCT* = 0'i32
  SPRING_SHEAR*  = 1'i32
  SPRING_BEND*   = 2'i32

proc sqrtf*(x: float32): float32 {.importc: "__builtin_sqrtf", nodecl.}

type
  IndenterSphere* = object
    active*: bool
    cx*, cy*, cz*: float32
    radius*: float32
    stiffness*: float32
    damping*: float32

  SoftLattice* = object
    numNodes*: int32
    numSprings*: int32
    gx*, gy*, gz*: float32
    floorY*: float32
    floorK*: float32
    floorC*: float32
    floorMu*: float32
    airDrag*: float32
    indenter*: IndenterSphere

    px* {.align(16).}: array[MAX_NODES, float32]
    py* {.align(16).}: array[MAX_NODES, float32]
    pz* {.align(16).}: array[MAX_NODES, float32]
    vx* {.align(16).}: array[MAX_NODES, float32]
    vy* {.align(16).}: array[MAX_NODES, float32]
    vz* {.align(16).}: array[MAX_NODES, float32]
    fx* {.align(16).}: array[MAX_NODES, float32]
    fy* {.align(16).}: array[MAX_NODES, float32]
    fz* {.align(16).}: array[MAX_NODES, float32]
    mass* {.align(16).}: array[MAX_NODES, float32]
    invMass* {.align(16).}: array[MAX_NODES, float32]

    idxA* {.align(16).}: array[MAX_SPRINGS, int32]
    idxB* {.align(16).}: array[MAX_SPRINGS, int32]
    restLen* {.align(16).}: array[MAX_SPRINGS, float32]
    stiffness* {.align(16).}: array[MAX_SPRINGS, float32]
    damping* {.align(16).}: array[MAX_SPRINGS, float32]
    kind* {.align(16).}: array[MAX_SPRINGS, int32]

proc resetLattice*(w: var SoftLattice) =
  w.numNodes = 0
  w.numSprings = 0
  w.gx = 0.0'f32
  w.gy = -9.81'f32
  w.gz = 0.0'f32
  w.floorY = 0.0'f32
  w.floorK = 4500.0'f32
  w.floorC = 45.0'f32
  w.floorMu = 0.45'f32
  w.airDrag = 0.15'f32
  w.indenter.active = false

proc addNode*(w: var SoftLattice, x, y, z, mass: float32): int32 =
  if w.numNodes >= MAX_NODES:
    return -1'i32
  let id = w.numNodes
  w.numNodes += 1
  w.px[id] = x
  w.py[id] = y
  w.pz[id] = z
  w.vx[id] = 0.0'f32
  w.vy[id] = 0.0'f32
  w.vz[id] = 0.0'f32
  w.fx[id] = 0.0'f32
  w.fy[id] = 0.0'f32
  w.fz[id] = 0.0'f32
  if mass <= 0.0'f32:
    w.mass[id] = 0.0'f32
    w.invMass[id] = 0.0'f32
  else:
    w.mass[id] = mass
    w.invMass[id] = 1.0'f32 / mass
  return id

proc addSpring*(w: var SoftLattice, a, b: int32, k, kd: float32, kind: int32) =
  if w.numSprings >= MAX_SPRINGS or a < 0 or b < 0 or a >= w.numNodes or b >= w.numNodes:
    return
  let dx = w.px[b] - w.px[a]
  let dy = w.py[b] - w.py[a]
  let dz = w.pz[b] - w.pz[a]
  let d = sqrtf(dx * dx + dy * dy + dz * dz)
  let s = w.numSprings
  w.numSprings += 1
  w.idxA[s] = a
  w.idxB[s] = b
  w.restLen[s] = d
  w.stiffness[s] = k
  w.damping[s] = kd
  w.kind[s] = kind

proc buildBlockLattice*(
  w: var SoftLattice,
  nx, ny, nz: int32,
  ox, oy, oz: float32,
  spacing, nodeMass: float32,
  kStruct, kdStruct: float32,
  kShear, kdShear: float32,
  kBend, kdBend: float32
) =
  proc idx(ix, iy, iz, ny, nz: int32): int32 {.inline.} =
    (ix * ny + iy) * nz + iz

  for ix in 0..<nx:
    for iy in 0..<ny:
      for iz in 0..<nz:
        let x = ox + float32(ix) * spacing
        let y = oy + float32(iy) * spacing
        let z = oz + float32(iz) * spacing
        discard addNode(w, x, y, z, nodeMass)

  for ix in 0..<nx:
    for iy in 0..<ny:
      for iz in 0..<nz:
        let a = idx(ix, iy, iz, ny, nz)
        # Structural springs (+X, +Y, +Z)
        if ix + 1 < nx: addSpring(w, a, idx(ix + 1, iy, iz, ny, nz), kStruct, kdStruct, SPRING_STRUCT)
        if iy + 1 < ny: addSpring(w, a, idx(ix, iy + 1, iz, ny, nz), kStruct, kdStruct, SPRING_STRUCT)
        if iz + 1 < nz: addSpring(w, a, idx(ix, iy, iz + 1, ny, nz), kStruct, kdStruct, SPRING_STRUCT)

        # Shear springs: face diagonals
        if ix + 1 < nx and iy + 1 < ny:
          addSpring(w, a, idx(ix + 1, iy + 1, iz, ny, nz), kShear, kdShear, SPRING_SHEAR)
          addSpring(w, idx(ix + 1, iy, iz, ny, nz), idx(ix, iy + 1, iz, ny, nz), kShear, kdShear, SPRING_SHEAR)
        if ix + 1 < nx and iz + 1 < nz:
          addSpring(w, a, idx(ix + 1, iy, iz + 1, ny, nz), kShear, kdShear, SPRING_SHEAR)
          addSpring(w, idx(ix + 1, iy, iz, ny, nz), idx(ix, iy, iz + 1, ny, nz), kShear, kdShear, SPRING_SHEAR)
        if iy + 1 < ny and iz + 1 < nz:
          addSpring(w, a, idx(ix, iy + 1, iz + 1, ny, nz), kShear, kdShear, SPRING_SHEAR)
          addSpring(w, idx(ix, iy + 1, iz, ny, nz), idx(ix, iy, iz + 1, ny, nz), kShear, kdShear, SPRING_SHEAR)

        # Shear springs: 4 space diagonals per voxel
        if ix + 1 < nx and iy + 1 < ny and iz + 1 < nz:
          addSpring(w, idx(ix, iy, iz, ny, nz), idx(ix + 1, iy + 1, iz + 1, ny, nz), kShear * 0.7'f32, kdShear, SPRING_SHEAR)
          addSpring(w, idx(ix + 1, iy, iz, ny, nz), idx(ix, iy + 1, iz + 1, ny, nz), kShear * 0.7'f32, kdShear, SPRING_SHEAR)
          addSpring(w, idx(ix, iy + 1, iz, ny, nz), idx(ix + 1, iy, iz + 1, ny, nz), kShear * 0.7'f32, kdShear, SPRING_SHEAR)
          addSpring(w, idx(ix, iy, iz + 1, ny, nz), idx(ix + 1, iy + 1, iz, ny, nz), kShear * 0.7'f32, kdShear, SPRING_SHEAR)

        # Bending springs (2-hop along axes)
        if ix + 2 < nx: addSpring(w, a, idx(ix + 2, iy, iz, ny, nz), kBend, kdBend, SPRING_BEND)
        if iy + 2 < ny: addSpring(w, a, idx(ix, iy + 2, iz, ny, nz), kBend, kdBend, SPRING_BEND)
        if iz + 2 < nz: addSpring(w, a, idx(ix, iy, iz + 2, ny, nz), kBend, kdBend, SPRING_BEND)
