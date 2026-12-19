const
  NX* = 20
  NY* = 20
  NZ* = 20
  NCELLS* = NX * NY * NZ
  NU* = (NX + 1) * NY * NZ
  NV* = NX * (NY + 1) * NZ
  NW* = NX * NY * (NZ + 1)
  DX* = 1.0'f32 / float32(NX)
  INV_DX* = float32(NX)

  CellAir* = 0'u8
  CellFluid* = 1'u8
  CellSolid* = 2'u8

{.compile: "apic_simd.c".}
proc simd_dot_f32*(a: ptr float32, b: ptr float32, n: int32): float32 {.importc, header: "apic_simd.h".}
proc simd_axpy_f32*(y: ptr float32, alpha: float32, x: ptr float32, n: int32) {.importc, header: "apic_simd.h".}
proc simd_xpby_f32*(p: ptr float32, z: ptr float32, beta: float32, n: int32) {.importc, header: "apic_simd.h".}

type
  MacGrid* = object
    u*: array[NU, float32]
    v*: array[NV, float32]
    w*: array[NW, float32]
    mu*: array[NU, float32]
    mv*: array[NV, float32]
    mw*: array[NW, float32]
    cellType*: array[NCELLS, uint8]
    pressure*: array[NCELLS, float32]
    rhs*: array[NCELLS, float32]
    r*: array[NCELLS, float32]
    z*: array[NCELLS, float32]
    p*: array[NCELLS, float32]
    ap*: array[NCELLS, float32]
    diagInv*: array[NCELLS, float32]
    lastCgResidual*: float32
    lastCgIters*: int32

proc cIdx*(i, j, k: int): int {.inline.} = (i * NY + j) * NZ + k
proc uIdx*(i, j, k: int): int {.inline.} = (i * NY + j) * NZ + k
proc vIdx*(i, j, k: int): int {.inline.} = (i * (NY + 1) + j) * NZ + k
proc wIdx*(i, j, k: int): int {.inline.} = (i * NY + j) * (NZ + 1) + k

proc clearVelocities*(g: var MacGrid) =
  for i in 0..<NU:
    g.u[i] = 0.0'f32
    g.mu[i] = 0.0'f32
  for i in 0..<NV:
    g.v[i] = 0.0'f32
    g.mv[i] = 0.0'f32
  for i in 0..<NW:
    g.w[i] = 0.0'f32
    g.mw[i] = 0.0'f32

proc initSolids*(g: var MacGrid) =
  for i in 0..<NX:
    for j in 0..<NY:
      for k in 0..<NZ:
        let isOuterWall = (i == 0 or i == NX - 1 or j == 0 or j == NY - 1 or k == 0 or k == NZ - 1)
        # Interior solid weir block at tank floor to trigger swirling vortex shedding
        let isWeir = (i >= 10 and i <= 11 and j >= 1 and j <= 5 and k >= 6 and k <= 13)
        g.cellType[cIdx(i, j, k)] = if isOuterWall or isWeir: CellSolid else: CellAir

proc normalizeVelocities*(g: var MacGrid) =
  for i in 0..<NU:
    if g.mu[i] > 1e-8'f32: g.u[i] /= g.mu[i]
  for i in 0..<NV:
    if g.mv[i] > 1e-8'f32: g.v[i] /= g.mv[i]
  for i in 0..<NW:
    if g.mw[i] > 1e-8'f32: g.w[i] /= g.mw[i]

proc enforceSolidBoundaries*(g: var MacGrid) =
  for i in 0..<NX:
    for j in 0..<NY:
      for k in 0..<NZ:
        if g.cellType[cIdx(i, j, k)] == CellSolid:
          g.u[uIdx(i, j, k)] = 0.0'f32
          g.u[uIdx(i + 1, j, k)] = 0.0'f32
          g.v[vIdx(i, j, k)] = 0.0'f32
          g.v[vIdx(i, j + 1, k)] = 0.0'f32
          g.w[wIdx(i, j, k)] = 0.0'f32
          g.w[wIdx(i, j, k + 1)] = 0.0'f32

proc applyGravity*(g: var MacGrid, dt: float32) =
  let dv = -9.81'f32 * dt
  for i in 0..<NX:
    for j in 1..<NY:
      for k in 0..<NZ:
        let idx = vIdx(i, j, k)
        if g.mv[idx] > 1e-8'f32:
          g.v[idx] += dv

proc applyLaplacian*(g: var MacGrid, x: ptr float32, ax: ptr float32) =
  let xArr = cast[ptr UncheckedArray[float32]](x)
  let axArr = cast[ptr UncheckedArray[float32]](ax)
  for i in 0..<NX:
    for j in 0..<NY:
      for k in 0..<NZ:
        let c = cIdx(i, j, k)
        if g.cellType[c] != CellFluid:
          axArr[c] = 0.0'f32
          continue
        let xc = xArr[c]
        var diag = 0.0'f32
        var off = 0.0'f32

        # 6 neighbors (Dirichlet p=0 in Air, Neumann dp/dn=0 in Solid)
        if i > 0:
          let nb = cIdx(i - 1, j, k)
          let ct = g.cellType[nb]
          if ct != CellSolid:
            diag += 1.0'f32
            if ct == CellFluid: off += xArr[nb]
        if i + 1 < NX:
          let nb = cIdx(i + 1, j, k)
          let ct = g.cellType[nb]
          if ct != CellSolid:
            diag += 1.0'f32
            if ct == CellFluid: off += xArr[nb]
        if j > 0:
          let nb = cIdx(i, j - 1, k)
          let ct = g.cellType[nb]
          if ct != CellSolid:
            diag += 1.0'f32
            if ct == CellFluid: off += xArr[nb]
        if j + 1 < NY:
          let nb = cIdx(i, j + 1, k)
          let ct = g.cellType[nb]
          if ct != CellSolid:
            diag += 1.0'f32
            if ct == CellFluid: off += xArr[nb]
        if k > 0:
          let nb = cIdx(i, j, k - 1)
          let ct = g.cellType[nb]
          if ct != CellSolid:
            diag += 1.0'f32
            if ct == CellFluid: off += xArr[nb]
        if k + 1 < NZ:
          let nb = cIdx(i, j, k + 1)
          let ct = g.cellType[nb]
          if ct != CellSolid:
            diag += 1.0'f32
            if ct == CellFluid: off += xArr[nb]

        axArr[c] = diag * xc - off

proc projectPressure*(g: var MacGrid, dt: float32) =
  let scale = DX / dt
  for i in 0..<NCELLS:
    g.pressure[i] = 0.0'f32
    g.rhs[i] = 0.0'f32
    g.r[i] = 0.0'f32
    g.z[i] = 0.0'f32
    g.p[i] = 0.0'f32
    g.ap[i] = 0.0'f32
    g.diagInv[i] = 0.0'f32

  # Build negative divergence RHS and Jacobi preconditioner diagonal
  for i in 1..<(NX - 1):
    for j in 1..<(NY - 1):
      for k in 1..<(NZ - 1):
        let c = cIdx(i, j, k)
        if g.cellType[c] != CellFluid: continue
        let divVal =
          (g.u[uIdx(i + 1, j, k)] - g.u[uIdx(i, j, k)]) +
          (g.v[vIdx(i, j + 1, k)] - g.v[vIdx(i, j, k)]) +
          (g.w[wIdx(i, j, k + 1)] - g.w[wIdx(i, j, k)])
        g.rhs[c] = -scale * divVal
        g.r[c] = g.rhs[c]

        var diag = 0.0'f32
        if g.cellType[cIdx(i - 1, j, k)] != CellSolid: diag += 1.0'f32
        if g.cellType[cIdx(i + 1, j, k)] != CellSolid: diag += 1.0'f32
        if g.cellType[cIdx(i, j - 1, k)] != CellSolid: diag += 1.0'f32
        if g.cellType[cIdx(i, j + 1, k)] != CellSolid: diag += 1.0'f32
        if g.cellType[cIdx(i, j, k - 1)] != CellSolid: diag += 1.0'f32
        if g.cellType[cIdx(i, j, k + 1)] != CellSolid: diag += 1.0'f32
        g.diagInv[c] = if diag > 0.0'f32: 1.0'f32 / diag else: 0.0'f32
        g.z[c] = g.r[c] * g.diagInv[c]
        g.p[c] = g.z[c]

  var rzOld = simd_dot_f32(addr g.r[0], addr g.z[0], int32(NCELLS))
  var iters: int32 = 0
  const MaxCgIters = 28

  if rzOld > 1e-12'f32:
    for it in 0..<MaxCgIters:
      iters = it + 1
      applyLaplacian(g, addr g.p[0], addr g.ap[0])
      let pAp = simd_dot_f32(addr g.p[0], addr g.ap[0], int32(NCELLS))
      if pAp <= 1e-20'f32: break
      let alpha = rzOld / pAp
      simd_axpy_f32(addr g.pressure[0], alpha, addr g.p[0], int32(NCELLS))
      simd_axpy_f32(addr g.r[0], -alpha, addr g.ap[0], int32(NCELLS))

      let rr = simd_dot_f32(addr g.r[0], addr g.r[0], int32(NCELLS))
      if rr < 1e-8'f32:
        rzOld = rr
        break

      for c in 0..<NCELLS:
        g.z[c] = g.r[c] * g.diagInv[c]
      let rzNew = simd_dot_f32(addr g.r[0], addr g.z[0], int32(NCELLS))
      let beta = rzNew / rzOld
      simd_xpby_f32(addr g.p[0], addr g.z[0], beta, int32(NCELLS))
      rzOld = rzNew

  g.lastCgResidual = rzOld
  g.lastCgIters = iters

  # Subtract pressure gradient on non-solid faces adjacent to Fluid cells
  let gradScale = dt / DX
  for i in 1..<NX:
    for j in 1..<(NY - 1):
      for k in 1..<(NZ - 1):
        let cL = g.cellType[cIdx(i - 1, j, k)]
        let cR = g.cellType[cIdx(i, j, k)]
        if cL != CellSolid and cR != CellSolid and (cL == CellFluid or cR == CellFluid):
          g.u[uIdx(i, j, k)] -= gradScale * (g.pressure[cIdx(i, j, k)] - g.pressure[cIdx(i - 1, j, k)])

  for i in 1..<(NX - 1):
    for j in 1..<NY:
      for k in 1..<(NZ - 1):
        let cB = g.cellType[cIdx(i, j - 1, k)]
        let cT = g.cellType[cIdx(i, j, k)]
        if cB != CellSolid and cT != CellSolid and (cB == CellFluid or cT == CellFluid):
          g.v[vIdx(i, j, k)] -= gradScale * (g.pressure[cIdx(i, j, k)] - g.pressure[cIdx(i, j - 1, k)])

  for i in 1..<(NX - 1):
    for j in 1..<(NY - 1):
      for k in 1..<NZ:
        let cBk = g.cellType[cIdx(i, j, k - 1)]
        let cFr = g.cellType[cIdx(i, j, k)]
        if cBk != CellSolid and cFr != CellSolid and (cBk == CellFluid or cFr == CellFluid):
          g.w[wIdx(i, j, k)] -= gradScale * (g.pressure[cIdx(i, j, k)] - g.pressure[cIdx(i, j, k - 1)])

  enforceSolidBoundaries(g)
