{.push checks: off.}

import sh_math

proc sh_eval_irradiance_simd*(
  r12, g12, b12: ptr float32,
  y12: ptr float32,
  outRgb: ptr float32
) {.importc.}

proc sh_accumulate_probe_simd*(
  dst12: ptr float32,
  src12: ptr float32,
  weight: float32
) {.importc.}

const
  GRID_X* = 6
  GRID_Y* = 4
  GRID_Z* = 6
  NUM_PROBES* = GRID_X * GRID_Y * GRID_Z
  BAKE_RAYS* = 64

  ROOM_MIN* = v3(-3.0'f32, 0.0'f32, -3.0'f32)
  ROOM_MAX* = v3( 3.0'f32, 3.0'f32,  3.0'f32)

type
  SceneHit* = object
    hit*: bool
    t*: float32
    pos*: Vec3
    nrm*: Vec3
    albedo*: Vec3
    emissive*: Vec3

proc probeIdx*(ix, iy, iz: int): int {.inline.} =
  (iy * GRID_Z + iz) * GRID_X + ix

proc probePos*(ix, iy, iz: int): Vec3 {.inline.} =
  let fx = float32(ix) / float32(GRID_X - 1)
  let fy = float32(iy) / float32(GRID_Y - 1)
  let fz = float32(iz) / float32(GRID_Z - 1)
  v3(
    ROOM_MIN.x + 0.35'f32 + fx * (ROOM_MAX.x - ROOM_MIN.x - 0.70'f32),
    ROOM_MIN.y + 0.25'f32 + fy * (ROOM_MAX.y - ROOM_MIN.y - 0.50'f32),
    ROOM_MIN.z + 0.35'f32 + fz * (ROOM_MAX.z - ROOM_MIN.z - 0.70'f32)
  )

proc intersectAABB(ro, rd, bmin, bmax: Vec3): tuple[hit: bool, t: float32, n: Vec3] =
  var tmin = 0.001'f32
  var tmax = 1e18'f32
  var hitAxis = 0
  var hitSign = 1.0'f32

  for ax in 0..2:
    let o = if ax == 0: ro.x elif ax == 1: ro.y else: ro.z
    let d = if ax == 0: rd.x elif ax == 1: rd.y else: rd.z
    let lo = if ax == 0: bmin.x elif ax == 1: bmin.y else: bmin.z
    let hi = if ax == 0: bmax.x elif ax == 1: bmax.y else: bmax.z

    if absF(d) < 1e-8'f32:
      if o < lo or o > hi:
        return (false, 1e18'f32, v3(0.0'f32, 0.0'f32, 0.0'f32))
    else:
      let invD = 1.0'f32 / d
      var t0 = (lo - o) * invD
      var t1 = (hi - o) * invD
      var sgn = -1.0'f32
      if t0 > t1:
        let tmp = t0
        t0 = t1
        t1 = tmp
        sgn = 1.0'f32
      if t0 > tmin:
        tmin = t0
        hitAxis = ax
        hitSign = sgn
      if t1 < tmax:
        tmax = t1
      if tmin > tmax:
        return (false, 1e18'f32, v3(0.0'f32, 0.0'f32, 0.0'f32))

  let n = if hitAxis == 0: v3(hitSign, 0.0'f32, 0.0'f32)
          elif hitAxis == 1: v3(0.0'f32, hitSign, 0.0'f32)
          else: v3(0.0'f32, 0.0'f32, hitSign)
  (true, tmin, n)

proc traceScene*(ro, rd: Vec3): SceneHit =
  var res = SceneHit(hit: false, t: 1e18'f32)

  # 1. Room bounds (6 inward-facing walls)
  # Floor (y = 0)
  if rd.y < -1e-6'f32:
    let t = (0.0'f32 - ro.y) / rd.y
    if t > 0.001'f32 and t < res.t:
      let p = ro + rd * t
      if p.x >= ROOM_MIN.x and p.x <= ROOM_MAX.x and p.z >= ROOM_MIN.z and p.z <= ROOM_MAX.z:
        let chk = (int32(p.x * 2.0'f32 + 10.0'f32) + int32(p.z * 2.0'f32 + 10.0'f32)) and 1
        res = SceneHit(
          hit: true, t: t, pos: p, nrm: v3(0.0'f32, 1.0'f32, 0.0'f32),
          albedo: if chk == 0: v3(0.76'f32, 0.74'f32, 0.70'f32) else: v3(0.54'f32, 0.52'f32, 0.50'f32),
          emissive: v3(0.0'f32, 0.0'f32, 0.0'f32)
        )

  # Ceiling (y = 3) with glowing central luminaire
  if rd.y > 1e-6'f32:
    let t = (ROOM_MAX.y - ro.y) / rd.y
    if t > 0.001'f32 and t < res.t:
      let p = ro + rd * t
      if p.x >= ROOM_MIN.x and p.x <= ROOM_MAX.x and p.z >= ROOM_MIN.z and p.z <= ROOM_MAX.z:
        let isLight = absF(p.x) < 0.85'f32 and absF(p.z) < 0.85'f32
        res = SceneHit(
          hit: true, t: t, pos: p, nrm: v3(0.0'f32, -1.0'f32, 0.0'f32),
          albedo: v3(0.72'f32, 0.72'f32, 0.74'f32),
          emissive: if isLight: v3(4.5'f32, 4.1'f32, 3.5'f32) else: v3(0.0'f32, 0.0'f32, 0.0'f32)
        )

  # Left wall (x = -3, Crimson)
  if rd.x < -1e-6'f32:
    let t = (ROOM_MIN.x - ro.x) / rd.x
    if t > 0.001'f32 and t < res.t:
      let p = ro + rd * t
      if p.y >= ROOM_MIN.y and p.y <= ROOM_MAX.y and p.z >= ROOM_MIN.z and p.z <= ROOM_MAX.z:
        res = SceneHit(
          hit: true, t: t, pos: p, nrm: v3(1.0'f32, 0.0'f32, 0.0'f32),
          albedo: v3(0.78'f32, 0.16'f32, 0.14'f32),
          emissive: v3(0.0'f32, 0.0'f32, 0.0'f32)
        )

  # Right wall (x = +3, Teal/Blue)
  if rd.x > 1e-6'f32:
    let t = (ROOM_MAX.x - ro.x) / rd.x
    if t > 0.001'f32 and t < res.t:
      let p = ro + rd * t
      if p.y >= ROOM_MIN.y and p.y <= ROOM_MAX.y and p.z >= ROOM_MIN.z and p.z <= ROOM_MAX.z:
        res = SceneHit(
          hit: true, t: t, pos: p, nrm: v3(-1.0'f32, 0.0'f32, 0.0'f32),
          albedo: v3(0.14'f32, 0.48'f32, 0.78'f32),
          emissive: v3(0.0'f32, 0.0'f32, 0.0'f32)
        )

  # Back wall (z = -3, warm ivory) + Front wall (z = +3)
  if rd.z < -1e-6'f32:
    let t = (ROOM_MIN.z - ro.z) / rd.z
    if t > 0.001'f32 and t < res.t:
      let p = ro + rd * t
      if p.x >= ROOM_MIN.x and p.x <= ROOM_MAX.x and p.y >= ROOM_MIN.y and p.y <= ROOM_MAX.y:
        res = SceneHit(
          hit: true, t: t, pos: p, nrm: v3(0.0'f32, 0.0'f32, 1.0'f32),
          albedo: v3(0.75'f32, 0.73'f32, 0.68'f32),
          emissive: v3(0.0'f32, 0.0'f32, 0.0'f32)
        )

  if rd.z > 1e-6'f32:
    let t = (ROOM_MAX.z - ro.z) / rd.z
    if t > 0.001'f32 and t < res.t:
      let p = ro + rd * t
      if p.x >= ROOM_MIN.x and p.x <= ROOM_MAX.x and p.y >= ROOM_MIN.y and p.y <= ROOM_MAX.y:
        res = SceneHit(
          hit: true, t: t, pos: p, nrm: v3(0.0'f32, 0.0'f32, -1.0'f32),
          albedo: v3(0.55'f32, 0.58'f32, 0.62'f32),
          emissive: v3(0.0'f32, 0.0'f32, 0.0'f32)
        )

  # 2. Central architectural pillar & gold pedestal box
  let box1 = intersectAABB(ro, rd, v3(-1.35'f32, 0.0'f32, -1.1'f32), v3(-0.35'f32, 1.85'f32, -0.1'f32))
  if box1.hit and box1.t < res.t:
    res = SceneHit(
      hit: true, t: box1.t, pos: ro + rd * box1.t, nrm: box1.n,
      albedo: v3(0.82'f32, 0.68'f32, 0.28'f32),
      emissive: v3(0.0'f32, 0.0'f32, 0.0'f32)
    )

  let box2 = intersectAABB(ro, rd, v3(0.45'f32, 0.0'f32, -0.6'f32), v3(1.45'f32, 1.05'f32, 0.45'f32))
  if box2.hit and box2.t < res.t:
    res = SceneHit(
      hit: true, t: box2.t, pos: ro + rd * box2.t, nrm: box2.n,
      albedo: v3(0.82'f32, 0.82'f32, 0.84'f32),
      emissive: v3(0.0'f32, 0.0'f32, 0.0'f32)
    )

  res

proc evalDirectLight*(pos, nrm: Vec3): Vec3 =
  # Area light center at (0, 2.98, 0)
  let lightPos = v3(0.0'f32, 2.96'f32, 0.0'f32)
  let toL = lightPos - pos
  let d2 = dot(toL, toL)
  let d = sqrtF(d2)
  let ldir = toL * (1.0'f32 / d)
  let ndotl = dot(nrm, ldir)
  if ndotl <= 0.0'f32:
    return v3(0.0'f32, 0.0'f32, 0.0'f32)
  let sh = traceScene(pos + nrm * 0.005'f32, ldir)
  if sh.hit and sh.t < d - 0.08'f32:
    return v3(0.0'f32, 0.0'f32, 0.0'f32)
  let atten = 12.0'f32 / (1.0'f32 + 0.35'f32 * d2)
  v3(1.0'f32, 0.92'f32, 0.78'f32) * (ndotl * atten)

proc bakeProbeGrid*(probes: var array[NUM_PROBES, ShProbe]) =
  let normWeight = (4.0'f32 * PI) / float32(BAKE_RAYS)
  var ybasis: array[12, float32]

  for iy in 0..<GRID_Y:
    for iz in 0..<GRID_Z:
      for ix in 0..<GRID_X:
        let idx = probeIdx(ix, iy, iz)
        let ppos = probePos(ix, iy, iz)
        for k in 0..<12:
          probes[idx].r[k] = 0.0'f32
          probes[idx].g[k] = 0.0'f32
          probes[idx].b[k] = 0.0'f32

        for r in 0..<BAKE_RAYS:
          let dir = fibonacciSphereDir(r, BAKE_RAYS)
          let h = traceScene(ppos, dir)
          var rad = v3(0.20'f32, 0.22'f32, 0.28'f32)
          if h.hit:
            let direct = evalDirectLight(h.pos, h.nrm)
            rad = h.emissive + (h.albedo * direct) * INV_PI

          evalSHBasis9(dir, ybasis)
          for k in 0..<9:
            let w = ybasis[k] * normWeight
            probes[idx].r[k] += rad.x * w
            probes[idx].g[k] += rad.y * w
            probes[idx].b[k] += rad.z * w

        # Apply Ramamoorthi-Hanrahan irradiance cosine lobe convolution A_l
        probes[idx].r[0] *= A0_COS
        probes[idx].g[0] *= A0_COS
        probes[idx].b[0] *= A0_COS
        for k in 1..3:
          probes[idx].r[k] *= A1_COS
          probes[idx].g[k] *= A1_COS
          probes[idx].b[k] *= A1_COS
        for k in 4..8:
          probes[idx].r[k] *= A2_COS
          probes[idx].g[k] *= A2_COS
          probes[idx].b[k] *= A2_COS

proc sampleTrilinearGI*(probes: var array[NUM_PROBES, ShProbe], pos, nrm: Vec3): Vec3 =
  let base = probePos(0, 0, 0)
  let top  = probePos(GRID_X - 1, GRID_Y - 1, GRID_Z - 1)
  let gx = clampF((pos.x - base.x) / (top.x - base.x) * float32(GRID_X - 1), 0.0'f32, float32(GRID_X - 1) - 0.001'f32)
  let gy = clampF((pos.y - base.y) / (top.y - base.y) * float32(GRID_Y - 1), 0.0'f32, float32(GRID_Y - 1) - 0.001'f32)
  let gz = clampF((pos.z - base.z) / (top.z - base.z) * float32(GRID_Z - 1), 0.0'f32, float32(GRID_Z - 1) - 0.001'f32)

  let ix0 = int(gx)
  let iy0 = int(gy)
  let iz0 = int(gz)
  let tx = gx - float32(ix0)
  let ty = gy - float32(iy0)
  let tz = gz - float32(iz0)

  var blended: ShProbe
  for k in 0..<12:
    blended.r[k] = 0.0'f32
    blended.g[k] = 0.0'f32
    blended.b[k] = 0.0'f32

  var totalW = 0.0'f32
  for dz in 0..1:
    let wz = if dz == 0: 1.0'f32 - tz else: tz
    for dy in 0..1:
      let wy = if dy == 0: 1.0'f32 - ty else: ty
      for dx in 0..1:
        let wx = if dx == 0: 1.0'f32 - tx else: tx
        let trilinear = wx * wy * wz
        let px = ix0 + dx
        let py = iy0 + dy
        let pz = iz0 + dz
        let ppos = probePos(px, py, pz)
        let dirToProbe = norm(ppos - pos)
        # Normal-visibility backface weight prevents color bleeding through thin pillars
        let vis = clampF(0.5'f32 * (dot(dirToProbe, nrm) + 1.0'f32), 0.05'f32, 1.0'f32)
        let w = trilinear * vis * vis
        let idx = probeIdx(px, py, pz)
        sh_accumulate_probe_simd(addr blended.r[0], addr probes[idx].r[0], w)
        sh_accumulate_probe_simd(addr blended.g[0], addr probes[idx].g[0], w)
        sh_accumulate_probe_simd(addr blended.b[0], addr probes[idx].b[0], w)
        totalW += w

  if totalW > 1e-6'f32:
    let invW = 1.0'f32 / totalW
    for k in 0..<9:
      blended.r[k] *= invW
      blended.g[k] *= invW
      blended.b[k] *= invW

  var ybasis: array[12, float32]
  evalSHBasis9(nrm, ybasis)
  var rgb: array[4, float32]
  sh_eval_irradiance_simd(addr blended.r[0], addr blended.g[0], addr blended.b[0], addr ybasis[0], addr rgb[0])
  v3(
    if rgb[0] > 0.0'f32: rgb[0] else: 0.0'f32,
    if rgb[1] > 0.0'f32: rgb[1] else: 0.0'f32,
    if rgb[2] > 0.0'f32: rgb[2] else: 0.0'f32
  )
