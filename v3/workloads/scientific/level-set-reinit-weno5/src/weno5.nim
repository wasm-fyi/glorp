import std/math
import levelset_shapes

proc weno5RowXSimd(
  row: ptr float64,
  nx: cint,
  invDx: float64,
  outMinus, outPlus: ptr float64
) {.importc: "weno5_row_x_simd", cdecl.}

proc weno5Scalar*(dm2, dm1, d0, dp1, dp2: float64): float64 {.inline.} =
  const eps = 1e-6
  let b0 = (13.0 / 12.0) * (dm2 - 2.0 * dm1 + d0) * (dm2 - 2.0 * dm1 + d0) +
           0.25 * (dm2 - 4.0 * dm1 + 3.0 * d0) * (dm2 - 4.0 * dm1 + 3.0 * d0)
  let b1 = (13.0 / 12.0) * (dm1 - 2.0 * d0 + dp1) * (dm1 - 2.0 * d0 + dp1) +
           0.25 * (dm1 - dp1) * (dm1 - dp1)
  let b2 = (13.0 / 12.0) * (d0 - 2.0 * dp1 + dp2) * (d0 - 2.0 * dp1 + dp2) +
           0.25 * (3.0 * d0 - 4.0 * dp1 + dp2) * (3.0 * d0 - 4.0 * dp1 + dp2)

  let a0 = 0.1 / ((b0 + eps) * (b0 + eps))
  let a1 = 0.6 / ((b1 + eps) * (b1 + eps))
  let a2 = 0.3 / ((b2 + eps) * (b2 + eps))

  let q0 = (1.0 / 3.0) * dm2 - (7.0 / 6.0) * dm1 + (11.0 / 6.0) * d0
  let q1 = (-1.0 / 6.0) * dm1 + (5.0 / 6.0) * d0 + (1.0 / 3.0) * dp1
  let q2 = (1.0 / 3.0) * d0 + (5.0 / 6.0) * dp1 - (1.0 / 6.0) * dp2
  (a0 * q0 + a1 * q1 + a2 * q2) / (a0 + a1 + a2)

proc godunovGradient*(phi0Val, dxm, dxp, dym, dyp: float64): float64 {.inline.} =
  if phi0Val > 0.0:
    let gx = max(max(dxm, 0.0), -min(dxp, 0.0))
    let gy = max(max(dym, 0.0), -min(dyp, 0.0))
    sqrt(gx * gx + gy * gy)
  elif phi0Val < 0.0:
    let gx = max(-min(dxm, 0.0), max(dxp, 0.0))
    let gy = max(-min(dym, 0.0), max(dyp, 0.0))
    sqrt(gx * gx + gy * gy)
  else:
    1.0

type
  WenoWorkspace* = object
    dxMinus*: seq[float64]
    dxPlus*: seq[float64]
    dyMinus*: seq[float64]
    dyPlus*: seq[float64]
    sign0*: seq[float64]
    subcellMask*: seq[uint8]
    subcellDist*: seq[float64]

proc initWorkspace*(g: LevelSetGrid, phi0: LevelSetGrid): WenoWorkspace =
  let nx = g.nx
  let ny = g.ny
  let n = nx * ny
  let st = g.stride
  let pad = g.pad
  let dx = g.dx

  result = WenoWorkspace(
    dxMinus: newSeq[float64](nx),
    dxPlus: newSeq[float64](nx),
    dyMinus: newSeq[float64](n),
    dyPlus: newSeq[float64](n),
    sign0: newSeq[float64](n),
    subcellMask: newSeq[uint8](n),
    subcellDist: newSeq[float64](n),
  )

  # Precompute smoothed sign S_eps(phi0) and Russo-Smereka subcell fix distance near zero contour
  for iy in 0 ..< ny:
    let py = iy + pad
    for ix in 0 ..< nx:
      let px = ix + pad
      let idx = iy * nx + ix
      let c = phi0.phi[py * st + px]
      let l = phi0.phi[py * st + px - 1]
      let r = phi0.phi[py * st + px + 1]
      let d = phi0.phi[(py - 1) * st + px]
      let u = phi0.phi[(py + 1) * st + px]

      result.sign0[idx] = c / sqrt(c * c + dx * dx)

      if c * l <= 0.0 or c * r <= 0.0 or c * d <= 0.0 or c * u <= 0.0:
        let gradX = max(abs(r - l) * 0.5, max(abs(c - l), abs(r - c))) / dx
        let gradY = max(abs(u - d) * 0.5, max(abs(c - d), abs(u - c))) / dx
        let gradNorm = max(sqrt(gradX * gradX + gradY * gradY), 1e-6)
        result.subcellMask[idx] = 1'u8
        result.subcellDist[idx] = c / gradNorm

proc computeRhs*(g: LevelSetGrid, ws: var WenoWorkspace, rhs: var seq[float64]) =
  let nx = g.nx
  let ny = g.ny
  let pad = g.pad
  let st = g.stride
  let invDx = 1.0 / g.dx

  # Column-wise WENO5 derivatives in y
  for iy in 0 ..< ny:
    let py = iy + pad
    let rowOut = iy * nx
    for ix in 0 ..< nx:
      let px = ix + pad
      let dm2 = (g.phi[(py - 2) * st + px] - g.phi[(py - 3) * st + px]) * invDx
      let dm1 = (g.phi[(py - 1) * st + px] - g.phi[(py - 2) * st + px]) * invDx
      let d0  = (g.phi[py * st + px]       - g.phi[(py - 1) * st + px]) * invDx
      let dp1 = (g.phi[(py + 1) * st + px] - g.phi[py * st + px])       * invDx
      let dp2 = (g.phi[(py + 2) * st + px] - g.phi[(py + 1) * st + px]) * invDx
      let dp3 = (g.phi[(py + 3) * st + px] - g.phi[(py + 2) * st + px]) * invDx

      ws.dyMinus[rowOut + ix] = weno5Scalar(dm2, dm1, d0, dp1, dp2)
      ws.dyPlus[rowOut + ix]  = weno5Scalar(dp3, dp2, dp1, d0, dm1)

  # Row-wise WENO5 derivatives in x (relaxed-SIMD f64x2) + Godunov Hamiltonian
  for iy in 0 ..< ny:
    let py = iy + pad
    let rowStart = py * st
    weno5RowXSimd(
      unsafeAddr g.phi[rowStart],
      cint(nx),
      invDx,
      addr ws.dxMinus[0],
      addr ws.dxPlus[0],
    )
    let base = iy * nx
    for ix in 0 ..< nx:
      let idx = base + ix
      if ws.subcellMask[idx] != 0'u8:
        # Russo-Smereka subcell fix preserves exact zero-contour placement
        let c = g.phi[rowStart + pad + ix]
        rhs[idx] = -(c - ws.subcellDist[idx]) * invDx
      else:
        let s0 = ws.sign0[idx]
        let grad = godunovGradient(s0, ws.dxMinus[ix], ws.dxPlus[ix], ws.dyMinus[idx], ws.dyPlus[idx])
        rhs[idx] = -s0 * (grad - 1.0)
