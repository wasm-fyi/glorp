/// Instant-NGP 16-level multi-resolution spatial hash grid encoding (Müller et al. 2022).
/// Stores quantized binary16 (f16) weights in a fixed hash table of T=2048 slots/level (F=2),
/// paired with fp32/fp64 Adam moments for in-situ radiance field fitting.

pub const NUM_LEVELS : Int = 16
pub const FEATURES_PER_LEVEL : Int = 2
pub const ENCODED_DIM : Int = 32
pub const TABLE_SIZE : Int = 2048
pub const TABLE_MASK : UInt = 2047U
pub const N_MIN : Double = 16.0
pub const GROWTH_FACTOR : Double = 1.2599210498948732 // (512 / 16)^(1/15)

pub struct HashGrid {
  level_res : Array[Int]
  level_dense : Array[Bool]
  weights_f16 : Array[Int]
  weights_f32 : Array[Double]
  adam_m : Array[Double]
  adam_v : Array[Double]
  mut lookups : Int
  mut collisions_hashed : Int
}

pub fn HashGrid::new(rng : Pcg32) -> HashGrid {
  let total_entries = NUM_LEVELS * TABLE_SIZE * FEATURES_PER_LEVEL
  let weights_f16 = Array::make(total_entries, 0)
  let weights_f32 = Array::make(total_entries, 0.0)
  let adam_m = Array::make(total_entries, 0.0)
  let adam_v = Array::make(total_entries, 0.0)
  let level_res = Array::make(NUM_LEVELS, 16)
  let level_dense = Array::make(NUM_LEVELS, false)

  let mut cur_res = N_MIN
  for l = 0; l < NUM_LEVELS; l = l + 1 {
    let r = cur_res.floor().to_int()
    level_res[l] = r
    level_dense[l] = r * r * r <= TABLE_SIZE
    cur_res = cur_res * GROWTH_FACTOR
  }

  // Uniform[-1e-4, 1e-4] initialization as in Instant-NGP
  for i = 0; i < total_entries; i = i + 1 {
    let w = (rng.next_f64() * 2.0 - 1.0) * 1.0e-3
    weights_f32[i] = w
    weights_f16[i] = quantize_f16(w)
  }

  {
    level_res,
    level_dense,
    weights_f16,
    weights_f32,
    adam_m,
    adam_v,
    lookups: 0,
    collisions_hashed: 0,
  }
}

fn spatial_hash(ix : Int, iy : Int, iz : Int, res : Int, dense : Bool) -> Int {
  if dense {
    let x = ix.abs() % res
    let y = iy.abs() % res
    let z = iz.abs() % res
    let idx = x + y * res + z * res * res
    idx & (TABLE_SIZE - 1)
  } else {
    let ux = ix.reinterpret_as_uint()
    let uy = iy.reinterpret_as_uint() * 2654435761U
    let uz = iz.reinterpret_as_uint() * 805459861U
    ((ux ^ uy ^ uz) & TABLE_MASK).reinterpret_as_int()
  }
}

/// Encode 3D point in [0, 1]^3 into 32-element multi-resolution trilinear hash features.
pub fn HashGrid::encode(
  self : HashGrid,
  p01 : Vec3,
  out_feat : Array[Double],
  use_f16 : Bool,
) -> Unit {
  let px = clamp_d(p01.x, 0.0, 0.99999)
  let py = clamp_d(p01.y, 0.0, 0.99999)
  let pz = clamp_d(p01.z, 0.0, 0.99999)

  for l = 0; l < NUM_LEVELS; l = l + 1 {
    let res = self.level_res[l]
    let dense = self.level_dense[l]
    let scale = (res - 1).to_double()
    let gx = px * scale
    let gy = py * scale
    let gz = pz * scale

    let x0 = gx.floor().to_int()
    let y0 = gy.floor().to_int()
    let z0 = gz.floor().to_int()
    let fx = gx - x0.to_double()
    let fy = gy - y0.to_double()
    let fz = gz - z0.to_double()

    let base_l = l * TABLE_SIZE * FEATURES_PER_LEVEL
    let mut acc0 = 0.0
    let mut acc1 = 0.0

    for dz = 0; dz < 2; dz = dz + 1 {
      let wz = if dz == 0 { 1.0 - fz } else { fz }
      for dy = 0; dy < 2; dy = dy + 1 {
        let wy = if dy == 0 { 1.0 - fy } else { fy }
        let wyz = wy * wz
        for dx = 0; dx < 2; dx = dx + 1 {
          let wx = if dx == 0 { 1.0 - fx } else { fx }
          let w = wx * wyz
          let slot = spatial_hash(x0 + dx, y0 + dy, z0 + dz, res, dense)
          let off = base_l + slot * FEATURES_PER_LEVEL
          if use_f16 {
            acc0 = acc0 + w * dequantize_f16(self.weights_f16[off])
            acc1 = acc1 + w * dequantize_f16(self.weights_f16[off + 1])
          } else {
            acc0 = acc0 + w * self.weights_f32[off]
            acc1 = acc1 + w * self.weights_f32[off + 1]
          }
          self.lookups = self.lookups + 1
          if !dense {
            self.collisions_hashed = self.collisions_hashed + 1
          }
        }
      }
    }

    out_feat[l * 2] = acc0
    out_feat[l * 2 + 1] = acc1
  }
}

/// Accumulate loss gradients wrt hash-grid weights for a training sample and apply Adam step.
pub fn HashGrid::backprop_and_step(
  self : HashGrid,
  p01 : Vec3,
  grad_feat : Array[Double],
  lr : Double,
  step_t : Int,
) -> Unit {
  let px = clamp_d(p01.x, 0.0, 0.99999)
  let py = clamp_d(p01.y, 0.0, 0.99999)
  let pz = clamp_d(p01.z, 0.0, 0.99999)

  let beta1 = 0.9
  let beta2 = 0.99
  let eps = 1.0e-8
  let b1_corr = 1.0 - @math.pow(beta1, step_t.to_double())
  let b2_corr = 1.0 - @math.pow(beta2, step_t.to_double())

  for l = 0; l < NUM_LEVELS; l = l + 1 {
    let res = self.level_res[l]
    let dense = self.level_dense[l]
    let scale = (res - 1).to_double()
    let gx = px * scale
    let gy = py * scale
    let gz = pz * scale

    let x0 = gx.floor().to_int()
    let y0 = gy.floor().to_int()
    let z0 = gz.floor().to_int()
    let fx = gx - x0.to_double()
    let fy = gy - y0.to_double()
    let fz = gz - z0.to_double()

    let g0 = grad_feat[l * 2]
    let g1 = grad_feat[l * 2 + 1]
    let base_l = l * TABLE_SIZE * FEATURES_PER_LEVEL

    for dz = 0; dz < 2; dz = dz + 1 {
      let wz = if dz == 0 { 1.0 - fz } else { fz }
      for dy = 0; dy < 2; dy = dy + 1 {
        let wy = if dy == 0 { 1.0 - fy } else { fy }
        let wyz = wy * wz
        for dx = 0; dx < 2; dx = dx + 1 {
          let wx = if dx == 0 { 1.0 - fx } else { fx }
          let w = wx * wyz
          let slot = spatial_hash(x0 + dx, y0 + dy, z0 + dz, res, dense)
          let off = base_l + slot * FEATURES_PER_LEVEL

          let grad0 = g0 * w
          let grad1 = g1 * w
          self.adam_m[off] = beta1 * self.adam_m[off] + (1.0 - beta1) * grad0
          self.adam_v[off] = beta2 * self.adam_v[off] + (1.0 - beta2) * grad0 * grad0
          let m_hat0 = self.adam_m[off] / b1_corr
          let v_hat0 = self.adam_v[off] / b2_corr
          let nw0 = clamp_d(self.weights_f32[off] - lr * m_hat0 / (v_hat0.sqrt() + eps), -4.0, 4.0)
          self.weights_f32[off] = nw0
          self.weights_f16[off] = quantize_f16(nw0)

          let off1 = off + 1
          self.adam_m[off1] = beta1 * self.adam_m[off1] + (1.0 - beta1) * grad1
          self.adam_v[off1] = beta2 * self.adam_v[off1] + (1.0 - beta2) * grad1 * grad1
          let m_hat1 = self.adam_m[off1] / b1_corr
          let v_hat1 = self.adam_v[off1] / b2_corr
          let nw1 = clamp_d(self.weights_f32[off1] - lr * m_hat1 / (v_hat1.sqrt() + eps), -4.0, 4.0)
          self.weights_f32[off1] = nw1
          self.weights_f16[off1] = quantize_f16(nw1)
        }
      }
    }
  }
}

/// Degree-4 Spherical Harmonics view-direction encoding (16 components).
pub fn encode_sh_dir(d : Vec3, out_sh : Array[Double]) -> Unit {
  let x = d.x
  let y = d.y
  let z = d.z
  let xx = x * x
  let yy = y * y
  let zz = z * z
  let xy = x * y
  let yz = y * z
  let xz = x * z

  out_sh[0] = 0.28209479177387814
  out_sh[1] = -0.4886025119029199 * y
  out_sh[2] = 0.4886025119029199 * z
  out_sh[3] = -0.4886025119029199 * x
  out_sh[4] = 1.0925484305920792 * xy
  out_sh[5] = -1.0925484305920792 * yz
  out_sh[6] = 0.31539156525252005 * (2.0 * zz - xx - yy)
  out_sh[7] = -1.0925484305920792 * xz
  out_sh[8] = 0.5462742152960396 * (xx - yy)
  out_sh[9] = -0.5900435899266435 * y * (3.0 * xx - yy)
  out_sh[10] = 2.890611442640554 * xy * z
  out_sh[11] = -0.4570457994644658 * y * (4.0 * zz - xx - yy)
  out_sh[12] = 0.3731763325901154 * z * (2.0 * zz - 3.0 * xx - 3.0 * yy)
  out_sh[13] = -0.4570457994644658 * x * (4.0 * zz - xx - yy)
  out_sh[14] = 1.445305721320277 * z * (xx - yy)
  out_sh[15] = -0.5900435899266435 * x * (xx - 3.0 * yy)
}
