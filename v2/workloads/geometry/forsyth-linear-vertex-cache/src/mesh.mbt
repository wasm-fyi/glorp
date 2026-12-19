// Procedural manifold mesh generators, deterministic triangle-soup shuffler,
// and GPU FIFO/LRU post-transform vertex cache ACMR/ATVR evaluators.

pub struct Mesh {
  num_verts : Int
  num_tris : Int
  indices : FixedArray[Int]
}

fn splitmix64(state : UInt64) -> (UInt64, UInt64) {
  let s = state + 0x9e3779b97f4a7c15UL
  let mut z = s
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  (s, z ^ (z >> 31))
}

pub fn make_torus_mesh(nu : Int, nv : Int, seed : UInt64) -> Mesh {
  let num_verts = nu * nv
  let num_tris = nu * nv * 2
  let indices = FixedArray::make(num_tris * 3, 0)
  let mut t = 0
  for i = 0; i < nu; i = i + 1 {
    let i1 = (i + 1) % nu
    for j = 0; j < nv; j = j + 1 {
      let j1 = (j + 1) % nv
      let v00 = i * nv + j
      let v10 = i1 * nv + j
      let v01 = i * nv + j1
      let v11 = i1 * nv + j1
      indices[t * 3] = v00
      indices[t * 3 + 1] = v10
      indices[t * 3 + 2] = v11
      t = t + 1
      indices[t * 3] = v00
      indices[t * 3 + 1] = v11
      indices[t * 3 + 2] = v01
      t = t + 1
    }
  }
  shuffle_triangles(indices, num_tris, seed)
  { num_verts, num_tris, indices }
}

pub fn make_grid_mesh(nx : Int, ny : Int, seed : UInt64) -> Mesh {
  let num_verts = (nx + 1) * (ny + 1)
  let num_tris = nx * ny * 2
  let indices = FixedArray::make(num_tris * 3, 0)
  let stride = ny + 1
  let mut t = 0
  for i = 0; i < nx; i = i + 1 {
    for j = 0; j < ny; j = j + 1 {
      let v00 = i * stride + j
      let v10 = (i + 1) * stride + j
      let v01 = i * stride + (j + 1)
      let v11 = (i + 1) * stride + (j + 1)
      if ((i + j) & 1) == 0 {
        indices[t * 3] = v00
        indices[t * 3 + 1] = v10
        indices[t * 3 + 2] = v11
        t = t + 1
        indices[t * 3] = v00
        indices[t * 3 + 1] = v11
        indices[t * 3 + 2] = v01
        t = t + 1
      } else {
        indices[t * 3] = v00
        indices[t * 3 + 1] = v10
        indices[t * 3 + 2] = v01
        t = t + 1
        indices[t * 3] = v10
        indices[t * 3 + 1] = v11
        indices[t * 3 + 2] = v01
        t = t + 1
      }
    }
  }
  shuffle_triangles(indices, num_tris, seed)
  { num_verts, num_tris, indices }
}

pub fn make_multi_component_mesh(clusters : Int, seg : Int, seed : UInt64) -> Mesh {
  let verts_per = seg * seg
  let tris_per = (seg - 1) * (seg - 1) * 2
  let num_verts = clusters * verts_per
  let num_tris = clusters * tris_per
  let indices = FixedArray::make(num_tris * 3, 0)
  let mut t = 0
  for c = 0; c < clusters; c = c + 1 {
    let base = c * verts_per
    for i = 0; i < seg - 1; i = i + 1 {
      for j = 0; j < seg - 1; j = j + 1 {
        let v00 = base + i * seg + j
        let v10 = base + (i + 1) * seg + j
        let v01 = base + i * seg + (j + 1)
        let v11 = base + (i + 1) * seg + (j + 1)
        indices[t * 3] = v00
        indices[t * 3 + 1] = v10
        indices[t * 3 + 2] = v11
        t = t + 1
        indices[t * 3] = v00
        indices[t * 3 + 1] = v11
        indices[t * 3 + 2] = v01
        t = t + 1
      }
    }
  }
  shuffle_triangles(indices, num_tris, seed)
  { num_verts, num_tris, indices }
}

fn shuffle_triangles(indices : FixedArray[Int], num_tris : Int, seed : UInt64) -> Unit {
  let mut st = seed
  let mut i = num_tris - 1
  while i > 0 {
    let (ns, rnd) = splitmix64(st)
    st = ns
    let j = (rnd % (i + 1).to_uint64()).to_int()
    if i != j {
      let a0 = indices[i * 3]
      let a1 = indices[i * 3 + 1]
      let a2 = indices[i * 3 + 2]
      indices[i * 3] = indices[j * 3]
      indices[i * 3 + 1] = indices[j * 3 + 1]
      indices[i * 3 + 2] = indices[j * 3 + 2]
      indices[j * 3] = a0
      indices[j * 3 + 1] = a1
      indices[j * 3 + 2] = a2
    }
    i = i - 1
  }
}

// Simulate FIFO post-transform vertex cache of given size and return (misses, acmr_x1000, atvr_x1000)
pub fn evaluate_fifo_cache(
  indices : FixedArray[Int],
  num_verts : Int,
  num_tris : Int,
  cache_size : Int,
) -> (Int, Int, Int) {
  let ring = FixedArray::make(cache_size, -1)
  let in_cache = FixedArray::make(num_verts, 0)
  let mut head = 0
  let mut misses = 0
  let total_idx = num_tris * 3
  for k = 0; k < total_idx; k = k + 1 {
    let v = indices[k]
    if in_cache[v] == 0 {
      misses = misses + 1
      let evicted = ring[head]
      if evicted >= 0 {
        in_cache[evicted] = 0
      }
      ring[head] = v
      in_cache[v] = 1
      head = head + 1
      if head == cache_size {
        head = 0
      }
    }
  }
  let acmr_x1000 = (misses * 1000 + num_tris / 2) / num_tris
  let atvr_x1000 = (misses * 1000 + num_verts / 2) / num_verts
  (misses, acmr_x1000, atvr_x1000)
}

// Order-independent multiset checksum over triangles to prove permutation integrity
pub fn triangle_multiset_hash(indices : FixedArray[Int], num_tris : Int) -> UInt64 {
  let mut sum1 = 0UL
  let mut sum2 = 0UL
  let mut xor_acc = 0UL
  for t = 0; t < num_tris; t = t + 1 {
    let a = indices[t * 3].to_uint64()
    let b = indices[t * 3 + 1].to_uint64()
    let c = indices[t * 3 + 2].to_uint64()
    let mut h = 14695981039346656037UL
    h = (h ^ a) * 1099511628211UL
    h = (h ^ b) * 1099511628211UL
    h = (h ^ c) * 1099511628211UL
    sum1 = sum1 + h
    sum2 = sum2 + (h ^ (h >> 23)) * 0x9e3779b97f4a7c15UL
    xor_acc = xor_acc ^ h
  }
  sum1 ^ (sum2 * 0xbf58476d1ce4e5b9UL) ^ xor_acc
}
