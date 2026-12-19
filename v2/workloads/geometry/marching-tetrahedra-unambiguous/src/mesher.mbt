pub struct Vec3 {
  x : Double
  y : Double
  z : Double
}

pub struct TetMesh {
  verts : Array[Vec3]
  tris : Array[Int] // flat triples (v0, v1, v2)
}

fn grid_corner_id(gx : Int, gy : Int, gz : Int) -> UInt64 {
  ((gz.to_uint64() << 20) | (gy.to_uint64() << 10) | gx.to_uint64()) + 1UL
}

fn canonical_edge_key(a : UInt64, b : UInt64) -> UInt64 {
  if a < b {
    (a << 32) | b
  } else {
    (b << 32) | a
  }
}

pub fn march_tetrahedra(mode : Int, iso : Double) -> TetMesh {
  let verts : Array[Vec3] = []
  let tris : Array[Int] = []
  let edge_map : Map[UInt64, Int] = Map::new()

  let slice_len = grid_nx * grid_ny
  let mut s0 = FixedArray::make(slice_len, 0.0)
  let mut s1 = FixedArray::make(slice_len, 0.0)
  fill_z_slice(s0, 0, mode)

  let cvals = FixedArray::make(8, 0.0)
  let cids = FixedArray::make(8, 0UL)
  let cx = FixedArray::make(8, 0.0)
  let cy = FixedArray::make(8, 0.0)
  let cz = FixedArray::make(8, 0.0)

  for z = 0; z < grid_nz - 1; z = z + 1 {
    fill_z_slice(s1, z + 1, mode)
    let zf0 = z.to_double()
    let zf1 = (z + 1).to_double()

    for y = 0; y < grid_ny - 1; y = y + 1 {
      let row0 = y * grid_nx
      let row1 = (y + 1) * grid_nx
      let yf0 = y.to_double()
      let yf1 = (y + 1).to_double()

      for x = 0; x < grid_nx - 1; x = x + 1 {
        let xf0 = x.to_double()
        let xf1 = (x + 1).to_double()

        cvals[0] = s0[row0 + x]
        cvals[1] = s0[row0 + x + 1]
        cvals[2] = s0[row1 + x]
        cvals[3] = s0[row1 + x + 1]
        cvals[4] = s1[row0 + x]
        cvals[5] = s1[row0 + x + 1]
        cvals[6] = s1[row1 + x]
        cvals[7] = s1[row1 + x + 1]

        // Quick cell reject if all corners have same sign
        let mut all_in = true
        let mut all_out = true
        for c = 0; c < 8; c = c + 1 {
          if cvals[c] < iso {
            all_out = false
          } else {
            all_in = false
          }
        }
        if all_in || all_out {
          continue
        }

        cids[0] = grid_corner_id(x, y, z)
        cids[1] = grid_corner_id(x + 1, y, z)
        cids[2] = grid_corner_id(x, y + 1, z)
        cids[3] = grid_corner_id(x + 1, y + 1, z)
        cids[4] = grid_corner_id(x, y, z + 1)
        cids[5] = grid_corner_id(x + 1, y, z + 1)
        cids[6] = grid_corner_id(x, y + 1, z + 1)
        cids[7] = grid_corner_id(x + 1, y + 1, z + 1)

        cx[0] = xf0; cy[0] = yf0; cz[0] = zf0
        cx[1] = xf1; cy[1] = yf0; cz[1] = zf0
        cx[2] = xf0; cy[2] = yf1; cz[2] = zf0
        cx[3] = xf1; cy[3] = yf1; cz[3] = zf0
        cx[4] = xf0; cy[4] = yf0; cz[4] = zf1
        cx[5] = xf1; cy[5] = yf0; cz[5] = zf1
        cx[6] = xf0; cy[6] = yf1; cz[6] = zf1
        cx[7] = xf1; cy[7] = yf1; cz[7] = zf1

        for ti = 0; ti < 6; ti = ti + 1 {
          let tet = kuhn_tets[ti]
          let mut mask = 0
          for lc = 0; lc < 4; lc = lc + 1 {
            if cvals[tet[lc]] < iso {
              mask = mask | (1 << lc)
            }
          }
          if mask == 0 || mask == 15 {
            continue
          }

          let row = tet_tri_table[mask]
          let mut k = 0
          while k < 6 && row[k] >= 0 {
            for vi = 0; vi < 3; vi = vi + 1 {
              let le = row[k + vi]
              let ep = tet_edges[le]
              let ga = tet[ep[0]]
              let gb = tet[ep[1]]
              let key = canonical_edge_key(cids[ga], cids[gb])
              let vid = match edge_map.get(key) {
                Some(existing) => existing
                None => {
                  let va = cvals[ga]
                  let vb = cvals[gb]
                  let denom = vb - va
                  let mut t = if denom.abs() > 1.0e-9 { (iso - va) / denom } else { 0.5 }
                  if t < 0.0 { t = 0.0 }
                  if t > 1.0 { t = 1.0 }
                  let px = cx[ga] + t * (cx[gb] - cx[ga])
                  let py = cy[ga] + t * (cy[gb] - cy[ga])
                  let pz = cz[ga] + t * (cz[gb] - cz[ga])
                  let id = verts.length()
                  verts.push({ x: px, y: py, z: pz })
                  edge_map[key] = id
                  id
                }
              }
              tris.push(vid)
            }
            k = k + 3
          }
        }
      }
    }

    // Rotate Z-slice buffers
    let tmp = s0
    s0 = s1
    s1 = tmp
  }

  { verts, tris }
}

pub fn check_manifold_and_measure(mesh : TetMesh) -> (Bool, Int, Int, Double, Double) {
  let edge_counts : Map[UInt64, Int] = Map::new()
  let num_tris = mesh.tris.length() / 3
  let mut area = 0.0
  let mut vol6 = 0.0

  for t = 0; t < num_tris; t = t + 1 {
    let i0 = mesh.tris[t * 3]
    let i1 = mesh.tris[t * 3 + 1]
    let i2 = mesh.tris[t * 3 + 2]

    let e0 = canonical_edge_key(i0.to_uint64() + 1UL, i1.to_uint64() + 1UL)
    let e1 = canonical_edge_key(i1.to_uint64() + 1UL, i2.to_uint64() + 1UL)
    let e2 = canonical_edge_key(i2.to_uint64() + 1UL, i0.to_uint64() + 1UL)
    edge_counts[e0] = edge_counts.get_or_default(e0, 0) + 1
    edge_counts[e1] = edge_counts.get_or_default(e1, 0) + 1
    edge_counts[e2] = edge_counts.get_or_default(e2, 0) + 1

    let v0 = mesh.verts[i0]
    let v1 = mesh.verts[i1]
    let v2 = mesh.verts[i2]

    let ux = v1.x - v0.x; let uy = v1.y - v0.y; let uz = v1.z - v0.z
    let vx = v2.x - v0.x; let vy = v2.y - v0.y; let vz = v2.z - v0.z
    let nx = uy * vz - uz * vy
    let ny = uz * vx - ux * vz
    let nz = ux * vy - uy * vx
    let n2 = nx * nx + ny * ny + nz * nz
    if n2 > 0.0 {
      area = area + 0.5 * n2.sqrt()
    }

    let cx = v1.y * v2.z - v1.z * v2.y
    let cy = v1.z * v2.x - v1.x * v2.z
    let cz = v1.x * v2.y - v1.y * v2.x
    vol6 = vol6 + (v0.x * cx + v0.y * cy + v0.z * cz)
  }

  let mut is_manifold = true
  let mut num_edges = 0
  for _k, cnt in edge_counts {
    num_edges = num_edges + 1
    if cnt != 2 {
      is_manifold = false
    }
  }

  let euler = mesh.verts.length() - num_edges + num_tris
  (is_manifold, num_edges, euler, area, vol6 / 6.0)
}
