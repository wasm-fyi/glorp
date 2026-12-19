///| Deterministic SplitMix64 PRNG
pub struct Rng {
  mut state : UInt64
}

///|
pub fn Rng::new(seed : UInt64) -> Rng {
  { state: seed }
}

///|
pub fn Rng::next_u64(self : Rng) -> UInt64 {
  self.state = self.state + 0x9e3779b97f4a7c15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

///| Uniform double in [-1.0, 1.0]
pub fn Rng::next_unit(self : Rng) -> Double {
  let u = (self.next_u64() >> 11).to_double() / 9007199254740992.0
  u * 2.0 - 1.0
}

///| Generate clustered high-dimensional manifold points (N points in D dimensions)
pub fn generate_manifold_points(
  n : Int,
  dim : Int,
  n_clusters : Int,
  seed : UInt64,
) -> Array[FixedArray[Double]] {
  let rng = Rng::new(seed)
  let centers : Array[FixedArray[Double]] = []
  for _c = 0; _c < n_clusters; _c = _c + 1 {
    let ctr = FixedArray::make(dim, 0.0)
    for d = 0; d < dim; d = d + 1 {
      ctr[d] = rng.next_unit() * 4.0
    }
    centers.push(ctr)
  }

  let pts : Array[FixedArray[Double]] = []
  for i = 0; i < n; i = i + 1 {
    let c = centers[i % n_clusters]
    let p = FixedArray::make(dim, 0.0)
    let phase = (i.to_double() * 0.13) + (i % n_clusters).to_double()
    for d = 0; d < dim; d = d + 1 {
      // Curved low-intrinsic-dimension sub-manifold embedded in D=16 space
      let manifold_offset = if d % 3 == 0 {
        0.75 * @math.sin(phase + d.to_double() * 0.4)
      } else if d % 3 == 1 {
        0.75 * @math.cos(phase * 0.7 - d.to_double() * 0.3)
      } else {
        0.25 * rng.next_unit()
      }
      p[d] = c[d] + manifold_offset + 0.08 * rng.next_unit()
    }
    pts.push(p)
  }
  pts
}
