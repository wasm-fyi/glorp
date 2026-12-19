/// Non-specular vertex along a light subpath stored for both BDPT VC and Photon VM.
pub struct LightVertex {
  pos : Vec3
  normal : Vec3
  wo : Vec3 // incoming light direction (pointing back toward previous light vertex)
  throughput : Vec3
  d_vcm : Double
  d_vc : Double
  d_vm : Double
  path_len : Int
  mat_id : Int
}

/// Spatial Hash Grid indexing LightVertices by quantized 3D voxel coordinates using @hashmap.HashMap.
pub struct LightHashGrid {
  inv_cell_size : Double
  radius : Double
  radius_sq : Double
  buckets : @hashmap.HashMap[Int64, Array[Int]]
  total_indexed : Int
}

fn pack_cell_key(ix : Int, iy : Int, iz : Int) -> Int64 {
  let bx = (ix + 1048576).to_int64() & 0x1fffffL
  let by = (iy + 1048576).to_int64() & 0x1fffffL
  let bz = (iz + 1048576).to_int64() & 0x1fffffL
  bx | (by << 21) | (bz << 42)
}

pub fn LightHashGrid::build(vertices : Array[LightVertex], radius : Double) -> LightHashGrid {
  let cell_size = max_d(radius * 2.0, 1.0e-4)
  let inv_cell_size = 1.0 / cell_size
  let buckets : @hashmap.HashMap[Int64, Array[Int]] = @hashmap.HashMap([], capacity=512)

  for i = 0; i < vertices.length(); i = i + 1 {
    let p = vertices[i].pos
    let ix = (p.x * inv_cell_size).floor().to_int()
    let iy = (p.y * inv_cell_size).floor().to_int()
    let iz = (p.z * inv_cell_size).floor().to_int()
    let key = pack_cell_key(ix, iy, iz)
    match buckets.get(key) {
      Some(arr) => arr.push(i)
      None => buckets.set(key, [i])
    }
  }

  {
    inv_cell_size,
    radius,
    radius_sq: radius * radius,
    buckets,
    total_indexed: vertices.length(),
  }
}

/// Range query returning all LightVertex indices within Euclidean distance `radius` of `pos`.
pub fn LightHashGrid::query(
  self : LightHashGrid,
  pos : Vec3,
  vertices : Array[LightVertex],
) -> Array[Int] {
  let out : Array[Int] = []
  let min_x = ((pos.x - self.radius) * self.inv_cell_size).floor().to_int()
  let max_x = ((pos.x + self.radius) * self.inv_cell_size).floor().to_int()
  let min_y = ((pos.y - self.radius) * self.inv_cell_size).floor().to_int()
  let max_y = ((pos.y + self.radius) * self.inv_cell_size).floor().to_int()
  let min_z = ((pos.z - self.radius) * self.inv_cell_size).floor().to_int()
  let max_z = ((pos.z + self.radius) * self.inv_cell_size).floor().to_int()

  for ix = min_x; ix <= max_x; ix = ix + 1 {
    for iy = min_y; iy <= max_y; iy = iy + 1 {
      for iz = min_z; iz <= max_z; iz = iz + 1 {
        let key = pack_cell_key(ix, iy, iz)
        match self.buckets.get(key) {
          Some(bucket) => {
            for j = 0; j < bucket.length(); j = j + 1 {
              let vi = bucket[j]
              let d2 = vertices[vi].pos.sub(pos).len_sq()
              if d2 <= self.radius_sq {
                out.push(vi)
              }
            }
          }
          None => ()
        }
      }
    }
  }
  out
}
