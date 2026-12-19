///| Branch-hinted Wasm 3.0 Biot-Savart core helpers from uvlm_hints.wat
extern "wasm" fn uvlm_vatistas_denom(
  r0_sq : Double,
  cross_sq : Double,
  rc_sq : Double,
) -> Double = "env" "uvlm_vatistas_denom"

///|
extern "wasm" fn uvlm_wake_active(
  dist_sq : Double,
  cutoff_sq : Double,
) -> Int = "env" "uvlm_wake_active"

///| Biot-Savart velocity induced by a single straight vortex filament A -> B with circulation 1.0
pub fn segment_biot_savart(
  target : Vec3,
  a : Vec3,
  b : Vec3,
  rc_sq : Double,
) -> Vec3 {
  let r0 = b.sub(a)
  let r1 = target.sub(a)
  let r2 = target.sub(b)
  let r0_sq = r0.norm2()
  if r0_sq < 1.0e-14 {
    return Vec3::zero()
  }
  let r1_sq = r1.norm2()
  let r2_sq = r2.norm2()
  if r1_sq < 1.0e-14 || r2_sq < 1.0e-14 {
    return Vec3::zero()
  }
  let cross = r1.cross(r2)
  let cross_sq = cross.norm2()
  let denom = uvlm_vatistas_denom(r0_sq, cross_sq, rc_sq)
  if denom == 0.0 {
    return Vec3::zero()
  }
  let r1_inv = 1.0 / r1_sq.sqrt()
  let r2_inv = 1.0 / r2_sq.sqrt()
  let dot_term = (r0.x * (r1.x * r1_inv - r2.x * r2_inv)) +
    (r0.y * (r1.y * r1_inv - r2.y * r2_inv)) +
    (r0.z * (r1.z * r1_inv - r2.z * r2_inv))
  let inv_4pi = 0.07957747154594767
  let scale = inv_4pi * dot_term * denom
  cross.scale(scale)
}

///| Velocity induced at `target` by unit-circulation vortex ring (p0 -> p1 -> p2 -> p3 -> p0)
pub fn ring_biot_savart(
  target : Vec3,
  ring : VortexRing,
  rc_sq : Double,
  cutoff_sq : Double,
) -> Vec3 {
  let center = ring.p0.add(ring.p2).scale(0.5)
  let d2 = target.sub(center).norm2()
  if uvlm_wake_active(d2, cutoff_sq) == 0 {
    return Vec3::zero()
  }
  let v01 = segment_biot_savart(target, ring.p0, ring.p1, rc_sq)
  let v12 = segment_biot_savart(target, ring.p1, ring.p2, rc_sq)
  let v23 = segment_biot_savart(target, ring.p2, ring.p3, rc_sq)
  let v30 = segment_biot_savart(target, ring.p3, ring.p0, rc_sq)
  v01.add(v12).add(v23).add(v30)
}
