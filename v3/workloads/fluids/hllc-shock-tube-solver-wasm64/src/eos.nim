{.push checks: off.}

const
  GAMMA* = 1.4'f32
  GAMMA_M1* = GAMMA - 1.0'f32
  INV_GAMMA_M1* = 1.0'f32 / GAMMA_M1
  RHO_FLOOR* = 1e-6'f32
  P_FLOOR* = 1e-6'f32

type
  ConsState* = object
    rho*: float32
    rhou*: float32
    rhov*: float32
    energy*: float32

  PrimState* = object
    rho*: float32
    u*: float32
    v*: float32
    p*: float32

proc sqrtf*(x: float32): float32 {.importc: "sqrtf", header: "<math.h>".}
proc fabsf*(x: float32): float32 {.importc: "fabsf", header: "<math.h>".}
proc glorpHeapReset*() {.importc: "glorp_heap_reset", header: "glorp_shim.h".}
proc xxh64*(input: pointer, length: csize_t, seed: uint64): uint64 {.importc: "XXH64", header: "xxhash.h".}

proc clampF*(x, lo, hi: float32): float32 {.inline.} =
  if x < lo: lo elif x > hi: hi else: x

proc consToPrim*(u: ConsState): PrimState {.inline.} =
  let rho = max(u.rho, RHO_FLOOR)
  let invRho = 1.0'f32 / rho
  let vx = u.rhou * invRho
  let vy = u.rhov * invRho
  let ke = 0.5'f32 * rho * (vx * vx + vy * vy)
  let p = max((u.energy - ke) * GAMMA_M1, P_FLOOR)
  PrimState(rho: rho, u: vx, v: vy, p: p)

proc primToCons*(w: PrimState): ConsState {.inline.} =
  let rho = max(w.rho, RHO_FLOOR)
  let p = max(w.p, P_FLOOR)
  let ke = 0.5'f32 * rho * (w.u * w.u + w.v * w.v)
  ConsState(
    rho: rho,
    rhou: rho * w.u,
    rhov: rho * w.v,
    energy: p * INV_GAMMA_M1 + ke,
  )

proc soundSpeed*(w: PrimState): float32 {.inline.} =
  sqrtf(GAMMA * max(w.p, P_FLOOR) / max(w.rho, RHO_FLOOR))

proc eulerFluxX*(w: PrimState): ConsState {.inline.} =
  let u = primToCons(w)
  ConsState(
    rho: u.rhou,
    rhou: u.rhou * w.u + w.p,
    rhov: u.rhov * w.u,
    energy: (u.energy + w.p) * w.u,
  )

proc eulerFluxY*(w: PrimState): ConsState {.inline.} =
  let u = primToCons(w)
  ConsState(
    rho: u.rhov,
    rhou: u.rhou * w.v,
    rhov: u.rhov * w.v + w.p,
    energy: (u.energy + w.p) * w.v,
  )
