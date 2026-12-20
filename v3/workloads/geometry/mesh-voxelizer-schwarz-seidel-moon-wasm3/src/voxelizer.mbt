pub let grid_dim : Int = 64
pub let grid_cols : Int = grid_dim * grid_dim // 4096 UInt64 Z-columns

fn clamp_int(v : Int, lo : Int, hi : Int) -> Int {
  if v < lo { lo } else if v > hi { hi } else { v }
}

fn floor_int(v : Double) -> Int {
  let i = v.to_int()
  if v < i.to_double() { i - 1 } else { i }
}

fn ceil_int(v : Double) -> Int {
  let i = v.to_int()
  if v > i.to_double() { i + 1 } else { i }
}

fn min3(a : Double, b : Double, c : Double) -> Double {
  let m = if a < b { a } else { b }
  if c < m { c } else { m }
}

fn max3(a : Double, b : Double, c : Double) -> Double {
  let m = if a > b { a } else { b }
  if c > m { c } else { m }
}

pub fn clear_grid(grid : FixedArray[UInt64]) -> Unit {
  for i = 0; i < grid_cols; i = i + 1 {
    grid[i] = 0UL
  }
}

/// Schwarz-Seidel (2010) conservative surface voxelization into bitpacked 64-bit Z-columns.
/// Every voxel [x, x+1] x [y, y+1] x [z, z+1] intersecting triangle `t` has bit `z` set.
pub fn voxelize_surface_conservative(mesh : TriMesh, grid : FixedArray[UInt64]) -> Unit {
  clear_grid(grid)
  let num_tris = mesh.tris.length() / 3
  let max_c = (grid_dim - 1).to_double()

  for t = 0; t < num_tris; t = t + 1 {
    let v0 = mesh.verts[mesh.tris[t * 3]]
    let v1 = mesh.verts[mesh.tris[t * 3 + 1]]
    let v2 = mesh.verts[mesh.tris[t * 3 + 2]]

    let e0x = v1.x - v0.x; let e0y = v1.y - v0.y; let e0z = v1.z - v0.z
    let e1x = v2.x - v1.x; let e1y = v2.y - v1.y; let e1z = v2.z - v1.z
    let e2x = v0.x - v2.x; let e2y = v0.y - v2.y; let e2z = v0.z - v2.z

    let nx = e0y * e1z - e0z * e1y
    let ny = e0z * e1x - e0x * e1z
    let nz = e0x * e1y - e0y * e1x
    if nx * nx + ny * ny + nz * nz < 1.0e-14 {
      continue
    }

    let min_x = clamp_int(floor_int(min3(v0.x, v1.x, v2.x)), 0, grid_dim - 1)
    let min_y = clamp_int(floor_int(min3(v0.y, v1.y, v2.y)), 0, grid_dim - 1)
    let min_z = clamp_int(floor_int(min3(v0.z, v1.z, v2.z)), 0, grid_dim - 1)
    let max_x = clamp_int(floor_int(max3(v0.x, v1.x, v2.x)), 0, grid_dim - 1)
    let max_y = clamp_int(floor_int(max3(v0.y, v1.y, v2.y)), 0, grid_dim - 1)
    let max_z = clamp_int(floor_int(max3(v0.z, v1.z, v2.z)), 0, grid_dim - 1)
    let _ = max_c

    // Plane-box overlap constants (unit voxel delta p = (1, 1, 1))
    let cx = if nx > 0.0 { 1.0 } else { 0.0 }
    let cy = if ny > 0.0 { 1.0 } else { 0.0 }
    let cz = if nz > 0.0 { 1.0 } else { 0.0 }
    let d1 = nx * (cx - v0.x) + ny * (cy - v0.y) + nz * (cz - v0.z)
    let d2 = nx * ((1.0 - cx) - v0.x) + ny * ((1.0 - cy) - v0.y) + nz * ((1.0 - cz) - v0.z)

    // 2D XY projection edge planes
    let sz = if nz >= 0.0 { 1.0 } else { -1.0 }
    let nxy0x = -e0y * sz; let nxy0y = e0x * sz
    let nxy1x = -e1y * sz; let nxy1y = e1x * sz
    let nxy2x = -e2y * sz; let nxy2y = e2x * sz
    let dxy0 = -(nxy0x * v0.x + nxy0y * v0.y) + (if nxy0x > 0.0 { nxy0x } else { 0.0 }) + (if nxy0y > 0.0 { nxy0y } else { 0.0 })
    let dxy1 = -(nxy1x * v1.x + nxy1y * v1.y) + (if nxy1x > 0.0 { nxy1x } else { 0.0 }) + (if nxy1y > 0.0 { nxy1y } else { 0.0 })
    let dxy2 = -(nxy2x * v2.x + nxy2y * v2.y) + (if nxy2x > 0.0 { nxy2x } else { 0.0 }) + (if nxy2y > 0.0 { nxy2y } else { 0.0 })

    // 2D YZ projection edge planes
    let sx = if nx >= 0.0 { 1.0 } else { -1.0 }
    let nyz0y = -e0z * sx; let nyz0z = e0y * sx
    let nyz1y = -e1z * sx; let nyz1z = e1y * sx
    let nyz2y = -e2z * sx; let nyz2z = e2y * sx
    let dyz0 = -(nyz0y * v0.y + nyz0z * v0.z) + (if nyz0y > 0.0 { nyz0y } else { 0.0 }) + (if nyz0z > 0.0 { nyz0z } else { 0.0 })
    let dyz1 = -(nyz1y * v1.y + nyz1z * v1.z) + (if nyz1y > 0.0 { nyz1y } else { 0.0 }) + (if nyz1z > 0.0 { nyz1z } else { 0.0 })
    let dyz2 = -(nyz2y * v2.y + nyz2z * v2.z) + (if nyz2y > 0.0 { nyz2y } else { 0.0 }) + (if nyz2z > 0.0 { nyz2z } else { 0.0 })

    // 2D ZX projection edge planes
    let sy = if ny >= 0.0 { 1.0 } else { -1.0 }
    let nzx0z = -e0x * sy; let nzx0x = e0z * sy
    let nzx1z = -e1x * sy; let nzx1x = e1z * sy
    let nzx2z = -e2x * sy; let nzx2x = e2z * sy
    let dzx0 = -(nzx0z * v0.z + nzx0x * v0.x) + (if nzx0z > 0.0 { nzx0z } else { 0.0 }) + (if nzx0x > 0.0 { nzx0x } else { 0.0 })
    let dzx1 = -(nzx1z * v1.z + nzx1x * v1.x) + (if nzx1z > 0.0 { nzx1z } else { 0.0 }) + (if nzx1x > 0.0 { nzx1x } else { 0.0 })
    let dzx2 = -(nzx2z * v2.z + nzx2x * v2.x) + (if nzx2z > 0.0 { nzx2z } else { 0.0 }) + (if nzx2x > 0.0 { nzx2x } else { 0.0 })

    let eps = 1.0e-7
    for y = min_y; y <= max_y; y = y + 1 {
      let py = y.to_double()
      for x = min_x; x <= max_x; x = x + 1 {
        let px = x.to_double()
        if nxy0x * px + nxy0y * py + dxy0 < -eps ||
           nxy1x * px + nxy1y * py + dxy1 < -eps ||
           nxy2x * px + nxy2y * py + dxy2 < -eps {
          continue
        }

        let mut col_mask = 0UL
        for z = min_z; z <= max_z; z = z + 1 {
          let pz = z.to_double()
          let p_dot = nx * px + ny * py + nz * pz
          if (p_dot + d1) * (p_dot + d2) > eps {
            continue
          }
          if nyz0y * py + nyz0z * pz + dyz0 < -eps ||
             nyz1y * py + nyz1z * pz + dyz1 < -eps ||
             nyz2y * py + nyz2z * pz + dyz2 < -eps {
            continue
          }
          if nzx0z * pz + nzx0x * px + dzx0 < -eps ||
             nzx1z * pz + nzx1x * px + dzx1 < -eps ||
             nzx2z * pz + nzx2x * px + dzx2 < -eps {
            continue
          }
          col_mask = col_mask | (1UL << z)
        }

        if col_mask != 0UL {
          let idx = y * grid_dim + x
          grid[idx] = grid[idx] | col_mask
        }
      }
    }
  }
}

fn is_top_left_edge(ax : Double, ay : Double, bx : Double, by : Double) -> Bool {
  let dy = by - ay
  let dx = bx - ax
  (dy < 0.0) || (dy == 0.0 && dx > 0.0)
}

/// Schwarz-Seidel (2010) watertight solid voxelization via 64-bit Z-column XOR flipping
/// with top-left edge tie-breaking at voxel centers (x + 0.5, y + 0.5, z + 0.5).
pub fn voxelize_solid_watertight(mesh : TriMesh, grid : FixedArray[UInt64]) -> Unit {
  clear_grid(grid)
  let num_tris = mesh.tris.length() / 3

  for t = 0; t < num_tris; t = t + 1 {
    let v0 = mesh.verts[mesh.tris[t * 3]]
    let v1 = mesh.verts[mesh.tris[t * 3 + 1]]
    let v2 = mesh.verts[mesh.tris[t * 3 + 2]]

    // Signed 2D area in XY
    let area2 = (v1.x - v0.x) * (v2.y - v0.y) - (v1.y - v0.y) * (v2.x - v0.x)
    if area2.abs() < 1.0e-12 {
      continue
    }

    // Ensure CCW order in XY for consistent edge tests, keeping vertex Z paired
    let (p0, p1, p2) = if area2 > 0.0 {
      (v0, v1, v2)
    } else {
      (v0, v2, v1)
    }
    let abs_area2 = area2.abs()

    let min_x = clamp_int(floor_int(min3(p0.x, p1.x, p2.x)), 0, grid_dim - 1)
    let min_y = clamp_int(floor_int(min3(p0.y, p1.y, p2.y)), 0, grid_dim - 1)
    let max_x = clamp_int(floor_int(max3(p0.x, p1.x, p2.x)), 0, grid_dim - 1)
    let max_y = clamp_int(floor_int(max3(p0.y, p1.y, p2.y)), 0, grid_dim - 1)

    let tl0 = is_top_left_edge(p1.x, p1.y, p2.x, p2.y)
    let tl1 = is_top_left_edge(p2.x, p2.y, p0.x, p0.y)
    let tl2 = is_top_left_edge(p0.x, p0.y, p1.x, p1.y)

    for y = min_y; y <= max_y; y = y + 1 {
      let cy = y.to_double() + 0.5
      for x = min_x; x <= max_x; x = x + 1 {
        let cx = x.to_double() + 0.5

        // Unnormalized barycentric edge functions (all >= 0 for CCW)
        let w0 = (p2.x - p1.x) * (cy - p1.y) - (p2.y - p1.y) * (cx - p1.x)
        if w0 < 0.0 || (w0 == 0.0 && !tl0) { continue }
        let w1 = (p0.x - p2.x) * (cy - p2.y) - (p0.y - p2.y) * (cx - p2.x)
        if w1 < 0.0 || (w1 == 0.0 && !tl1) { continue }
        let w2 = (p1.x - p0.x) * (cy - p0.y) - (p1.y - p0.y) * (cx - p0.x)
        if w2 < 0.0 || (w2 == 0.0 && !tl2) { continue }

        let inv_a = 1.0 / abs_area2
        let z_hit = (w0 * p0.z + w1 * p1.z + w2 * p2.z) * inv_a
        // Flip all voxels with center z + 0.5 >= z_hit => z >= ceil(z_hit - 0.5)
        let z_start = ceil_int(z_hit - 0.5)
        if z_start <= 0 {
          let idx = y * grid_dim + x
          grid[idx] = grid[idx] ^ 0xFFFFFFFFFFFFFFFFUL
        } else if z_start < grid_dim {
          let idx = y * grid_dim + x
          grid[idx] = grid[idx] ^ (0xFFFFFFFFFFFFFFFFUL << z_start)
        }
      }
    }
  }
}

pub fn popcount64(x_in : UInt64) -> Int {
  let mut x = x_in
  x = x - ((x >> 1) & 0x5555555555555555UL)
  x = (x & 0x3333333333333333UL) + ((x >> 2) & 0x3333333333333333UL)
  x = (x + (x >> 4)) & 0x0F0F0F0F0F0F0F0FUL
  ((x * 0x0101010101010101UL) >> 56).to_int()
}

pub fn count_occupied(grid : FixedArray[UInt64]) -> Int {
  let mut total = 0
  for i = 0; i < grid_cols; i = i + 1 {
    if grid[i] != 0UL {
      total = total + popcount64(grid[i])
    }
  }
  total
}

pub fn verify_vertices_on_surface(mesh : TriMesh, surface : FixedArray[UInt64]) -> Bool {
  for i = 0; i < mesh.verts.length(); i = i + 1 {
    let v = mesh.verts[i]
    let vx = clamp_int(floor_int(v.x), 0, grid_dim - 1)
    let vy = clamp_int(floor_int(v.y), 0, grid_dim - 1)
    let vz = clamp_int(floor_int(v.z), 0, grid_dim - 1)
    let col = surface[vy * grid_dim + vx]
    if ((col >> vz) & 1UL) == 0UL {
      return false
    }
  }
  true
}
