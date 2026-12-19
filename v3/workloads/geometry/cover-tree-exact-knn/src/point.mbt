// Point cloud synthesis on low-intrinsic-dimension manifolds embedded in 8D

pub struct Point {
  id : Int
  coords : FixedArray[Double]
}

pub fn Point::dist(self : Point, other : Point) -> Double {
  let mut acc = 0.0
  let d = self.coords.length()
  for i = 0; i < d; i = i + 1 {
    let diff = self.coords[i] - other.coords[i]
    acc += diff * diff
  }
  acc.sqrt()
}

pub fn splitmix64(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9e3779b97f4a7c15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn rand_unit(rng : Ref[UInt64]) -> Double {
  let u = (splitmix64(rng) >> 11).to_double() / 9007199254740992.0
  u * 2.0 - 1.0
}

// Generate points on a 3D torus-knot + clustered sphere manifold embedded into 8D
pub fn generate_manifold_cloud(n : Int, dim : Int, seed : UInt64) -> Array[Point] {
  let rng : Ref[UInt64] = { val: seed }
  let basis : Array[FixedArray[Double]] = Array(capacity=4)
  for b = 0; b < 4; b = b + 1 {
    let vec = FixedArray::make(dim, 0.0)
    for j = 0; j < dim; j = j + 1 {
      vec[j] = @math.cos(((b + 1) * (j + 1)).to_double() * 0.71 + b.to_double() * 1.1)
    }
    // Gram-Schmidt orthonormalization
    for prev = 0; prev < b; prev = prev + 1 {
      let mut dot = 0.0
      for j = 0; j < dim; j = j + 1 {
        dot += vec[j] * basis[prev][j]
      }
      for j = 0; j < dim; j = j + 1 {
        vec[j] = vec[j] - dot * basis[prev][j]
      }
    }
    let mut norm2 = 0.0
    for j = 0; j < dim; j = j + 1 {
      norm2 += vec[j] * vec[j]
    }
    let inv = 1.0 / norm2.sqrt()
    for j = 0; j < dim; j = j + 1 {
      vec[j] = vec[j] * inv
    }
    basis.push(vec)
  }

  let pts : Array[Point] = Array(capacity=n)
  let two_pi = 2.0 * @math.PI
  for i = 0; i < n; i = i + 1 {
    let u = two_pi * (0.5 + 0.5 * rand_unit(rng))
    let v = two_pi * (0.5 + 0.5 * rand_unit(rng))
    let mode = i % 3
    let c0 = if mode == 0 {
      (2.0 + @math.cos(3.0 * u)) * @math.cos(2.0 * u)
    } else if mode == 1 {
      1.6 * @math.sin(u) * @math.cos(v) + 2.5
    } else {
      -2.2 + 0.9 * @math.cos(u)
    }
    let c1 = if mode == 0 {
      (2.0 + @math.cos(3.0 * u)) * @math.sin(2.0 * u)
    } else if mode == 1 {
      1.6 * @math.sin(u) * @math.sin(v)
    } else {
      1.4 * @math.sin(v)
    }
    let c2 = if mode == 0 {
      @math.sin(3.0 * u)
    } else if mode == 1 {
      1.6 * @math.cos(u)
    } else {
      0.5 * @math.sin(2.0 * u + v)
    }
    let c3 = 0.35 * @math.cos(u - 2.0 * v)

    let coords = FixedArray::make(dim, 0.0)
    for j = 0; j < dim; j = j + 1 {
      let proj = c0 * basis[0][j] + c1 * basis[1][j] + c2 * basis[2][j] + c3 * basis[3][j]
      let noise = 0.015 * rand_unit(rng)
      coords[j] = proj + noise
    }
    pts.push({ id: i, coords })
  }
  pts
}
