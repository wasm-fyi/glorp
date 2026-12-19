// ============================================================================
// 3D Vector, 3x3 Tensor, Polar Decomposition & Symmetric 3x3 Jacobi Eigensolver
// ============================================================================

pub struct Vec3 {
  x : Double
  y : Double
  z : Double
}

pub fn abs_d(x : Double) -> Double {
  if x < 0.0 {
    -x
  } else {
    x
  }
}

pub fn clamp_d(x : Double, lo : Double, hi : Double) -> Double {
  if x < lo {
    lo
  } else if x > hi {
    hi
  } else {
    x
  }
}

pub fn Vec3::zero() -> Vec3 {
  { x: 0.0, y: 0.0, z: 0.0 }
}

pub fn Vec3::new(x : Double, y : Double, z : Double) -> Vec3 {
  { x, y, z }
}

pub fn Vec3::add(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x + o.x, y: self.y + o.y, z: self.z + o.z }
}

pub fn Vec3::sub(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x - o.x, y: self.y - o.y, z: self.z - o.z }
}

pub fn Vec3::scale(self : Vec3, s : Double) -> Vec3 {
  { x: self.x * s, y: self.y * s, z: self.z * s }
}

pub fn Vec3::dot(self : Vec3, o : Vec3) -> Double {
  self.x * o.x + self.y * o.y + self.z * o.z
}

pub fn Vec3::cross(self : Vec3, o : Vec3) -> Vec3 {
  {
    x: self.y * o.z - self.z * o.y,
    y: self.z * o.x - self.x * o.z,
    z: self.x * o.y - self.y * o.x,
  }
}

pub fn Vec3::norm_sq(self : Vec3) -> Double {
  self.x * self.x + self.y * self.y + self.z * self.z
}

pub fn Vec3::norm(self : Vec3) -> Double {
  self.norm_sq().sqrt()
}

pub fn Vec3::normalized(self : Vec3) -> Vec3 {
  let n = self.norm()
  if n > 1.0e-15 {
    self.scale(1.0 / n)
  } else {
    { x: 1.0, y: 0.0, z: 0.0 }
  }
}

pub fn Vec3::lerp(self : Vec3, o : Vec3, t : Double) -> Vec3 {
  let s = 1.0 - t
  {
    x: self.x * s + o.x * t,
    y: self.y * s + o.y * t,
    z: self.z * s + o.z * t,
  }
}

/// General 3x3 matrix stored row-major.
pub struct Mat3 {
  m00 : Double
  m01 : Double
  m02 : Double
  m10 : Double
  m11 : Double
  m12 : Double
  m20 : Double
  m21 : Double
  m22 : Double
}

pub fn Mat3::identity() -> Mat3 {
  {
    m00: 1.0,
    m01: 0.0,
    m02: 0.0,
    m10: 0.0,
    m11: 1.0,
    m12: 0.0,
    m20: 0.0,
    m21: 0.0,
    m22: 1.0,
  }
}

pub fn Mat3::from_cols(c0 : Vec3, c1 : Vec3, c2 : Vec3) -> Mat3 {
  {
    m00: c0.x,
    m01: c1.x,
    m02: c2.x,
    m10: c0.y,
    m11: c1.y,
    m12: c2.y,
    m20: c0.z,
    m21: c1.z,
    m22: c2.z,
  }
}

pub fn Mat3::col0(self : Mat3) -> Vec3 {
  { x: self.m00, y: self.m10, z: self.m20 }
}

pub fn Mat3::col1(self : Mat3) -> Vec3 {
  { x: self.m01, y: self.m11, z: self.m21 }
}

pub fn Mat3::col2(self : Mat3) -> Vec3 {
  { x: self.m02, y: self.m12, z: self.m22 }
}

pub fn Mat3::transpose(self : Mat3) -> Mat3 {
  {
    m00: self.m00,
    m01: self.m10,
    m02: self.m20,
    m10: self.m01,
    m11: self.m11,
    m12: self.m21,
    m20: self.m02,
    m21: self.m12,
    m22: self.m22,
  }
}

pub fn Mat3::mul_vec(self : Mat3, v : Vec3) -> Vec3 {
  {
    x: self.m00 * v.x + self.m01 * v.y + self.m02 * v.z,
    y: self.m10 * v.x + self.m11 * v.y + self.m12 * v.z,
    z: self.m20 * v.x + self.m21 * v.y + self.m22 * v.z,
  }
}

pub fn Mat3::mul(self : Mat3, b : Mat3) -> Mat3 {
  {
    m00: self.m00 * b.m00 + self.m01 * b.m10 + self.m02 * b.m20,
    m01: self.m00 * b.m01 + self.m01 * b.m11 + self.m02 * b.m21,
    m02: self.m00 * b.m02 + self.m01 * b.m12 + self.m02 * b.m22,
    m10: self.m10 * b.m00 + self.m11 * b.m10 + self.m12 * b.m20,
    m11: self.m10 * b.m01 + self.m11 * b.m11 + self.m12 * b.m21,
    m12: self.m10 * b.m02 + self.m11 * b.m12 + self.m12 * b.m22,
    m20: self.m20 * b.m00 + self.m21 * b.m10 + self.m22 * b.m20,
    m21: self.m20 * b.m01 + self.m21 * b.m11 + self.m22 * b.m21,
    m22: self.m20 * b.m02 + self.m21 * b.m12 + self.m22 * b.m22,
  }
}

pub fn Mat3::add(self : Mat3, b : Mat3) -> Mat3 {
  {
    m00: self.m00 + b.m00,
    m01: self.m01 + b.m01,
    m02: self.m02 + b.m02,
    m10: self.m10 + b.m10,
    m11: self.m11 + b.m11,
    m12: self.m12 + b.m12,
    m20: self.m20 + b.m20,
    m21: self.m21 + b.m21,
    m22: self.m22 + b.m22,
  }
}

pub fn Mat3::scale(self : Mat3, s : Double) -> Mat3 {
  {
    m00: self.m00 * s,
    m01: self.m01 * s,
    m02: self.m02 * s,
    m10: self.m10 * s,
    m11: self.m11 * s,
    m12: self.m12 * s,
    m20: self.m20 * s,
    m21: self.m21 * s,
    m22: self.m22 * s,
  }
}

pub fn Mat3::det(self : Mat3) -> Double {
  self.m00 * (self.m11 * self.m22 - self.m12 * self.m21) -
  self.m01 * (self.m10 * self.m22 - self.m12 * self.m20) +
  self.m02 * (self.m10 * self.m21 - self.m11 * self.m20)
}

pub fn Mat3::try_invert(self : Mat3) -> Mat3? {
  let c00 = self.m11 * self.m22 - self.m12 * self.m21
  let c01 = -(self.m10 * self.m22 - self.m12 * self.m20)
  let c02 = self.m10 * self.m21 - self.m11 * self.m20
  let d = self.m00 * c00 + self.m01 * c01 + self.m02 * c02
  if abs_d(d) < 1.0e-18 {
    return None
  }
  let inv = 1.0 / d
  let c10 = -(self.m01 * self.m22 - self.m02 * self.m21)
  let c11 = self.m00 * self.m22 - self.m02 * self.m20
  let c12 = -(self.m00 * self.m21 - self.m01 * self.m20)
  let c20 = self.m01 * self.m12 - self.m02 * self.m11
  let c21 = -(self.m00 * self.m12 - self.m02 * self.m10)
  let c22 = self.m00 * self.m11 - self.m01 * self.m10
  Some({
    m00: c00 * inv,
    m01: c10 * inv,
    m02: c20 * inv,
    m10: c01 * inv,
    m11: c11 * inv,
    m12: c21 * inv,
    m20: c02 * inv,
    m21: c12 * inv,
    m22: c22 * inv,
  })
}

/// Extracts closest proper rotation R from deformation gradient F = R * S
/// via Higham's scaled Newton-Schulz polar iteration: R_{k+1} = 0.5*(gamma*R_k + R_k^{-T}/gamma).
pub fn Mat3::polar_rotation(self : Mat3, iters : Int) -> Mat3 {
  let mut r = self
  for _k = 0; _k < iters; _k = _k + 1 {
    match r.try_invert() {
      Some(rinv) => {
        let rit = rinv.transpose()
        let next = r.add(rit).scale(0.5)
        // Check quick convergence
        let diff = abs_d(next.m00 - r.m00) +
          abs_d(next.m11 - r.m11) +
          abs_d(next.m22 - r.m22) +
          abs_d(next.m01 - r.m01) +
          abs_d(next.m02 - r.m02) +
          abs_d(next.m12 - r.m12)
        r = next
        if diff < 1.0e-10 {
          break
        }
      }
      None => return Mat3::identity()
    }
  }
  // Ensure proper rotation det(R) > 0 (handle inverted element safely)
  if r.det() < 0.0 {
    r.scale(-1.0)
  } else {
    r
  }
}

/// Symmetric 3x3 stress/strain/separation tensor.
pub struct SymMat3 {
  xx : Double
  yy : Double
  zz : Double
  xy : Double
  xz : Double
  yz : Double
}

pub fn SymMat3::zero() -> SymMat3 {
  { xx: 0.0, yy: 0.0, zz: 0.0, xy: 0.0, xz: 0.0, yz: 0.0 }
}

pub fn SymMat3::outer(v : Vec3, s : Double) -> SymMat3 {
  {
    xx: v.x * v.x * s,
    yy: v.y * v.y * s,
    zz: v.z * v.z * s,
    xy: v.x * v.y * s,
    xz: v.x * v.z * s,
    yz: v.y * v.z * s,
  }
}

/// O'Brien & Hodgins directional tensor operator m(v) = (v (x) v) / ||v||.
pub fn SymMat3::dir_tensor(v : Vec3) -> SymMat3 {
  let n = v.norm()
  if n < 1.0e-15 {
    SymMat3::zero()
  } else {
    SymMat3::outer(v, 1.0 / n)
  }
}

pub fn SymMat3::add(self : SymMat3, o : SymMat3) -> SymMat3 {
  {
    xx: self.xx + o.xx,
    yy: self.yy + o.yy,
    zz: self.zz + o.zz,
    xy: self.xy + o.xy,
    xz: self.xz + o.xz,
    yz: self.yz + o.yz,
  }
}

pub fn SymMat3::sub(self : SymMat3, o : SymMat3) -> SymMat3 {
  {
    xx: self.xx - o.xx,
    yy: self.yy - o.yy,
    zz: self.zz - o.zz,
    xy: self.xy - o.xy,
    xz: self.xz - o.xz,
    yz: self.yz - o.yz,
  }
}

pub fn SymMat3::scale(self : SymMat3, s : Double) -> SymMat3 {
  {
    xx: self.xx * s,
    yy: self.yy * s,
    zz: self.zz * s,
    xy: self.xy * s,
    xz: self.xz * s,
    yz: self.yz * s,
  }
}

pub fn SymMat3::trace(self : SymMat3) -> Double {
  self.xx + self.yy + self.zz
}

pub fn SymMat3::frobenius_sq(self : SymMat3) -> Double {
  self.xx * self.xx +
  self.yy * self.yy +
  self.zz * self.zz +
  2.0 * (self.xy * self.xy + self.xz * self.xz + self.yz * self.yz)
}

pub fn SymMat3::to_mat3(self : SymMat3) -> Mat3 {
  {
    m00: self.xx,
    m01: self.xy,
    m02: self.xz,
    m10: self.xy,
    m11: self.yy,
    m12: self.yz,
    m20: self.xz,
    m21: self.yz,
    m22: self.zz,
  }
}

/// Rotates a symmetric tensor into world space: R * S * R^T.
pub fn SymMat3::rotate(self : SymMat3, r : Mat3) -> SymMat3 {
  let m = r.mul(self.to_mat3()).mul(r.transpose())
  {
    xx: m.m00,
    yy: m.m11,
    zz: m.m22,
    xy: 0.5 * (m.m01 + m.m10),
    xz: 0.5 * (m.m02 + m.m20),
    yz: 0.5 * (m.m12 + m.m21),
  }
}

pub struct Eigen3 {
  l0 : Double // largest principal eigenvalue
  l1 : Double
  l2 : Double // smallest principal eigenvalue
  v0 : Vec3   // eigenvector for l0
  v1 : Vec3
  v2 : Vec3
}

/// Full cyclic Jacobi eigensolver for 3x3 symmetric tensors.
/// Returns eigenvalues sorted descending (l0 >= l1 >= l2) with orthonormal eigenvectors.
pub fn SymMat3::eigen(self : SymMat3) -> Eigen3 {
  let a = [
    self.xx, self.xy, self.xz,
    self.xy, self.yy, self.yz,
    self.xz, self.yz, self.zz,
  ]
  // Eigenvector columns stored row-major in v (initially identity)
  let v = [
    1.0, 0.0, 0.0,
    0.0, 1.0, 0.0,
    0.0, 0.0, 1.0,
  ]

  for _sweep = 0; _sweep < 12; _sweep = _sweep + 1 {
    let off = abs_d(a[1]) + abs_d(a[2]) + abs_d(a[5])
    if off < 1.0e-13 {
      break
    }
    let pairs = [(0, 1), (0, 2), (1, 2)]
    for k = 0; k < 3; k = k + 1 {
      let (p, q) = pairs[k]
      let apq = a[p * 3 + q]
      if abs_d(apq) < 1.0e-15 {
        continue
      }
      let app = a[p * 3 + p]
      let aqq = a[q * 3 + q]
      let tau = (aqq - app) / (2.0 * apq)
      let t = if tau >= 0.0 {
        1.0 / (tau + (1.0 + tau * tau).sqrt())
      } else {
        -1.0 / (-tau + (1.0 + tau * tau).sqrt())
      }
      let c = 1.0 / (1.0 + t * t).sqrt()
      let s = t * c

      a[p * 3 + p] = app - t * apq
      a[q * 3 + q] = aqq + t * apq
      a[p * 3 + q] = 0.0
      a[q * 3 + p] = 0.0

      // Update remaining off-diagonal element r != p, q
      let r = 3 - p - q
      let arp = a[r * 3 + p]
      let arq = a[r * 3 + q]
      let nrp = c * arp - s * arq
      let nrq = s * arp + c * arq
      a[r * 3 + p] = nrp
      a[p * 3 + r] = nrp
      a[r * 3 + q] = nrq
      a[q * 3 + r] = nrq

      // Accumulate Givens rotation into eigenvectors V
      for row = 0; row < 3; row = row + 1 {
        let vp = v[row * 3 + p]
        let vq = v[row * 3 + q]
        v[row * 3 + p] = c * vp - s * vq
        v[row * 3 + q] = s * vp + c * vq
      }
    }
  }

  let vals = [a[0], a[4], a[8]]
  let vecs = [
    Vec3::new(v[0], v[3], v[6]).normalized(),
    Vec3::new(v[1], v[4], v[7]).normalized(),
    Vec3::new(v[2], v[5], v[8]).normalized(),
  ]

  // Sort descending by eigenvalue (3-element bubble sort)
  for pass = 0; pass < 2; pass = pass + 1 {
    for i = 0; i < 2 - pass; i = i + 1 {
      if vals[i] < vals[i + 1] {
        let tv = vals[i]
        vals[i] = vals[i + 1]
        vals[i + 1] = tv
        let te = vecs[i]
        vecs[i] = vecs[i + 1]
        vecs[i + 1] = te
      }
    }
  }

  {
    l0: vals[0],
    l1: vals[1],
    l2: vals[2],
    v0: vecs[0],
    v1: vecs[1],
    v2: vecs[2],
  }
}

/// Spectral decomposition into tensile (positive) and compressive (negative) parts:
/// sigma = sigma+ + sigma-, where sigma+ = sum max(0, li) vi (x) vi.
pub fn Eigen3::split_tensile_compressive(self : Eigen3) -> (SymMat3, SymMat3) {
  let mut pos = SymMat3::zero()
  let mut neg = SymMat3::zero()

  if self.l0 > 0.0 {
    pos = pos.add(SymMat3::outer(self.v0, self.l0))
  } else {
    neg = neg.add(SymMat3::outer(self.v0, self.l0))
  }
  if self.l1 > 0.0 {
    pos = pos.add(SymMat3::outer(self.v1, self.l1))
  } else {
    neg = neg.add(SymMat3::outer(self.v1, self.l1))
  }
  if self.l2 > 0.0 {
    pos = pos.add(SymMat3::outer(self.v2, self.l2))
  } else {
    neg = neg.add(SymMat3::outer(self.v2, self.l2))
  }
  (pos, neg)
}
