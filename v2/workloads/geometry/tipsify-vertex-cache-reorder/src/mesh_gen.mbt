priv struct TriMesh {
  num_verts : Int
  num_tris : Int
  indices : FixedArray[Int]
}

fn splitmix64(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9E3779B97F4A7C15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

fn scramble_triangles(indices : FixedArray[Int], num_tris : Int, seed : UInt64) -> Unit {
  let rng : Ref[UInt64] = { val: seed }
  for t = num_tris - 1; t > 0; t = t - 1 {
    let j = (splitmix64(rng) % (t + 1).to_uint64()).to_int()
    if j != t {
      for k = 0; k < 3; k = k + 1 {
        let a = indices[t * 3 + k]
        indices[t * 3 + k] = indices[j * 3 + k]
        indices[j * 3 + k] = a
      }
    }
  }
}

fn make_grid_mesh(nx : Int, ny : Int, seed : UInt64) -> TriMesh {
  let num_verts = nx * ny
  let num_tris = (nx - 1) * (ny - 1) * 2
  let indices = FixedArray::make(num_tris * 3, 0)
  let mut t = 0
  for y = 0; y < ny - 1; y = y + 1 {
    for x = 0; x < nx - 1; x = x + 1 {
      let v00 = y * nx + x
      let v10 = v00 + 1
      let v01 = v00 + nx
      let v11 = v01 + 1
      indices[t * 3 + 0] = v00
      indices[t * 3 + 1] = v10
      indices[t * 3 + 2] = v11
      t = t + 1
      indices[t * 3 + 0] = v00
      indices[t * 3 + 1] = v11
      indices[t * 3 + 2] = v01
      t = t + 1
    }
  }
  scramble_triangles(indices, num_tris, seed)
  { num_verts, num_tris, indices }
}

fn make_torus_mesh(nu : Int, nv : Int, seed : UInt64) -> TriMesh {
  let num_verts = nu * nv
  let num_tris = nu * nv * 2
  let indices = FixedArray::make(num_tris * 3, 0)
  let mut t = 0
  for u = 0; u < nu; u = u + 1 {
    let u1 = (u + 1) % nu
    for v = 0; v < nv; v = v + 1 {
      let v1 = (v + 1) % nv
      let v00 = u * nv + v
      let v10 = u1 * nv + v
      let v11 = u1 * nv + v1
      let v01 = u * nv + v1
      indices[t * 3 + 0] = v00
      indices[t * 3 + 1] = v10
      indices[t * 3 + 2] = v11
      t = t + 1
      indices[t * 3 + 0] = v00
      indices[t * 3 + 1] = v11
      indices[t * 3 + 2] = v01
      t = t + 1
    }
  }
  scramble_triangles(indices, num_tris, seed)
  { num_verts, num_tris, indices }
}
