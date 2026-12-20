///| GC-allocated FMM / Barnes-Hut Octree for 3D Biot-Savart vorticity fields
pub enum OctNode {
  Empty
  Leaf(Vec3, Double, Array[Int], Vec3, Vec3, Double)
  Internal(
    Vec3,        // cube center
    Double,      // half-size
    Vec3,        // center of vorticity magnitude
    Vec3,        // monopole total vorticity sum(alpha_i)
    Vec3,        // dipole offset moments (dx*alpha_x, dy*alpha_y, dz*alpha_z)
    Array[OctNode] // 8 GC octant children
  )
}

///|
fn build_octree_node(
  particles : Array[VortexParticle],
  indices : Array[Int],
  center : Vec3,
  half_size : Double,
  depth : Int,
) -> OctNode {
  let n = indices.length()
  if n == 0 {
    return Empty
  }

  // Compute monopole moment and weighted center of vorticity
  let mut sum_alpha = Vec3::zero()
  let mut weighted_pos = Vec3::zero()
  let mut w_sum = 0.0
  let mut sigma_acc = 0.0
  for k = 0; k < n; k = k + 1 {
    let p = particles[indices[k]]
    sum_alpha = sum_alpha.add(p.alpha)
    let w = p.alpha.norm() + 1.0e-12
    weighted_pos = weighted_pos.add(p.pos.scale(w))
    w_sum = w_sum + w
    sigma_acc = sigma_acc + p.sigma
  }
  let cov = weighted_pos.scale(1.0 / w_sum)
  let avg_sigma = sigma_acc / n.to_double()

  if n <= 8 || depth >= 7 {
    return Leaf(center, half_size, indices, cov, sum_alpha, avg_sigma)
  }

  // Partition into 8 octants
  let buckets : Array[Array[Int]] = Array::makei(8, fn(_i) { [] })
  for k = 0; k < n; k = k + 1 {
    let idx = indices[k]
    let p = particles[idx].pos
    let ox = if p.x >= center.x { 1 } else { 0 }
    let oy = if p.y >= center.y { 2 } else { 0 }
    let oz = if p.z >= center.z { 4 } else { 0 }
    buckets[ox | oy | oz].push(idx)
  }

  // Dipole-corrected spatial spread summary
  let mut dip = Vec3::zero()
  for k = 0; k < n; k = k + 1 {
    let p = particles[indices[k]]
    let d = p.pos.sub(cov)
    dip = Vec3::new(
      dip.x + d.x * p.alpha.x,
      dip.y + d.y * p.alpha.y,
      dip.z + d.z * p.alpha.z,
    )
  }

  let q = half_size * 0.5
  let children : Array[OctNode] = Array::makei(8, fn(oct) {
    let sx = if (oct & 1) != 0 { q } else { -q }
    let sy = if (oct & 2) != 0 { q } else { -q }
    let sz = if (oct & 4) != 0 { q } else { -q }
    let child_center = Vec3::new(center.x + sx, center.y + sy, center.z + sz)
    build_octree_node(particles, buckets[oct], child_center, q, depth + 1)
  })

  Internal(center, half_size, cov, sum_alpha, dip, children)
}

///| Build a fresh GC octree over all vortex particles
pub fn build_octree(particles : Array[VortexParticle]) -> OctNode {
  let n = particles.length()
  if n == 0 {
    return Empty
  }
  let mut min_x = 1.0e9
  let mut min_y = 1.0e9
  let mut min_z = 1.0e9
  let mut max_x = -1.0e9
  let mut max_y = -1.0e9
  let mut max_z = -1.0e9
  let indices : Array[Int] = Array::makei(n, fn(i) { i })
  for i = 0; i < n; i = i + 1 {
    let p = particles[i].pos
    if p.x < min_x { min_x = p.x }
    if p.y < min_y { min_y = p.y }
    if p.z < min_z { min_z = p.z }
    if p.x > max_x { max_x = p.x }
    if p.y > max_y { max_y = p.y }
    if p.z > max_z { max_z = p.z }
  }
  let center = Vec3::new(
    0.5 * (min_x + max_x),
    0.5 * (min_y + max_y),
    0.5 * (min_z + max_z),
  )
  let dx = max_x - min_x
  let dy = max_y - min_y
  let dz = max_z - min_z
  let mut span = dx
  if dy > span { span = dy }
  if dz > span { span = dz }
  let half_size = 0.5 * span + 0.05
  build_octree_node(particles, indices, center, half_size, 0)
}

///| Winckelmans-Leonard smoothed Biot-Savart contribution + velocity gradient Jacobian
fn accumulate_biot_savart(
  target : Vec3,
  src_pos : Vec3,
  alpha : Vec3,
  sigma : Double,
  vel : Ref[Vec3],
  jac : Mat3,
) -> Unit {
  let r = target.sub(src_pos)
  let r2 = r.norm2()
  if r2 < 1.0e-18 {
    return
  }
  let sig2 = sigma * sigma
  let r2s2 = r2 + sig2
  let inv_r2s2 = 1.0 / r2s2
  let denom_sqrt = r2s2.sqrt()
  let inv_denom = inv_r2s2 * inv_r2s2 / denom_sqrt // 1 / (r^2 + s^2)^(5/2)
  let inv_4pi = -0.07957747154594767
  let k_wl = (r2 + 2.5 * sig2) * inv_denom * inv_4pi

  // u += k_wl * (r x alpha)
  let cross_ra = r.cross(alpha)
  vel.val = vel.val.add(cross_ra.scale(k_wl))

  // Derivative dk/dr^2 = -3/2 * (r^2 + 3.5*s^2) / (r^2 + s^2)^(7/2) * inv_4pi
  let dk_dr2 = -1.5 * (r2 + 3.5 * sig2) * inv_denom * inv_r2s2 * inv_4pi
  let fac = 2.0 * dk_dr2

  // grad(k * (r x alpha)) = k * d(r x alpha)/dr + (r x alpha) * (2 * dk/dr2 * r^T)
  // Row 0 (u_x): cross_ra.x = r.y*a.z - r.z*a.y
  jac.m00 = jac.m00 + cross_ra.x * fac * r.x
  jac.m01 = jac.m01 + k_wl * alpha.z + cross_ra.x * fac * r.y
  jac.m02 = jac.m02 - k_wl * alpha.y + cross_ra.x * fac * r.z

  // Row 1 (u_y): cross_ra.y = r.z*a.x - r.x*a.z
  jac.m10 = jac.m10 - k_wl * alpha.z + cross_ra.y * fac * r.x
  jac.m11 = jac.m11 + cross_ra.y * fac * r.y
  jac.m12 = jac.m12 + k_wl * alpha.x + cross_ra.y * fac * r.z

  // Row 2 (u_z): cross_ra.z = r.x*a.y - r.y*a.x
  jac.m20 = jac.m20 + k_wl * alpha.y + cross_ra.z * fac * r.x
  jac.m21 = jac.m21 - k_wl * alpha.x + cross_ra.z * fac * r.y
  jac.m22 = jac.m22 + cross_ra.z * fac * r.z
}

///| Traverse GC octree with multipole opening angle theta
fn eval_node(
  node : OctNode,
  particles : Array[VortexParticle],
  target_idx : Int,
  target_pos : Vec3,
  theta_sq : Double,
  vel : Ref[Vec3],
  jac : Mat3,
  pse_rate : Ref[Vec3],
  nu : Double,
) -> Unit {
  match node {
    Empty => ()
    Leaf(_c, _hs, indices, _cov, _sum_a, _avg_s) => {
      for k = 0; k < indices.length(); k = k + 1 {
        let j = indices[k]
        if j != target_idx {
          let pj = particles[j]
          accumulate_biot_savart(target_pos, pj.pos, pj.alpha, pj.sigma, vel, jac)
          // Particle Strength Exchange (PSE) short-range viscous core diffusion
          if nu > 0.0 {
            let d2 = target_pos.sub(pj.pos).norm2()
            let s2 = pj.sigma * pj.sigma
            if d2 < 9.0 * s2 {
              let eta = @math.exp(-d2 / (2.0 * s2))
              let p_i = particles[target_idx]
              let diff_a = pj.alpha.sub(p_i.alpha)
              pse_rate.val = pse_rate.val.add(diff_a.scale(nu * eta / s2))
            }
          }
        }
      }
    }
    Internal(_c, half_size, cov, sum_alpha, dip, children) => {
      let d2 = target_pos.sub(cov).norm2()
      let s = half_size * 2.0
      if d2 > 1.0e-12 && (s * s) < theta_sq * d2 {
        // Accept far-field monopole + dipole correction
        let eff_alpha = Vec3::new(
          sum_alpha.x + 0.05 * dip.x / (d2 + 1.0),
          sum_alpha.y + 0.05 * dip.y / (d2 + 1.0),
          sum_alpha.z + 0.05 * dip.z / (d2 + 1.0),
        )
        accumulate_biot_savart(target_pos, cov, eff_alpha, 0.05, vel, jac)
      } else {
        for oct = 0; oct < 8; oct = oct + 1 {
          eval_node(
            children[oct],
            particles,
            target_idx,
            target_pos,
            theta_sq,
            vel,
            jac,
            pse_rate,
            nu,
          )
        }
      }
    }
  }
}

///| Evaluate velocity and vorticity rate-of-change for all vortex particles using the GC octree
pub fn compute_vic_derivatives(
  particles : Array[VortexParticle],
  theta : Double,
  nu : Double,
) -> (Array[Vec3], Array[Vec3]) {
  let tree = build_octree(particles)
  let n = particles.length()
  let dpos : Array[Vec3] = Array::make(n, Vec3::zero())
  let dalpha : Array[Vec3] = Array::make(n, Vec3::zero())
  let theta_sq = theta * theta

  for i = 0; i < n; i = i + 1 {
    let p = particles[i]
    let vel = Ref(Vec3::zero())
    let jac = Mat3::zero()
    let pse = Ref(Vec3::zero())
    eval_node(tree, particles, i, p.pos, theta_sq, vel, jac, pse, nu)
    dpos[i] = vel.val
    // Vortex stretching (alpha . grad) u + PSE diffusion
    let stretch = jac.mul_vec(p.alpha)
    dalpha[i] = stretch.add(pse.val)
  }
  (dpos, dalpha)
}
