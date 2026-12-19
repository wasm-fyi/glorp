const SN_N : Int = 28
const SN_CELLS : Int = 27 // SN_N - 1

priv struct SurfaceMesh {
  vx : Array[Double]
  vy : Array[Double]
  vz : Array[Double]
  cell_i : Array[Int]
  cell_j : Array[Int]
  cell_k : Array[Int]
  quads : Array[Int] // 4 vertex indices per quad
  tris : Array[Int]  // 3 vertex indices per triangle
}

fn SurfaceMesh::new() -> SurfaceMesh {
  {
    vx: [],
    vy: [],
    vz: [],
    cell_i: [],
    cell_j: [],
    cell_k: [],
    quads: [],
    tris: [],
  }
}

fn fast_sin(x_in : Double) -> Double {
  let two_pi = 6.283185307179586
  let pi = 3.141592653589793
  let k = (x_in / two_pi + (if x_in >= 0.0 { 0.5 } else { -0.5 })).to_int()
  let mut x = x_in - k.to_double() * two_pi
  if x > pi {
    x = x - two_pi
  }
  if x < -pi {
    x = x + two_pi
  }
  let x2 = x * x
  x * (1.0 - x2 * (1.0 / 6.0 - x2 * (1.0 / 120.0 - x2 * (1.0 / 5040.0))))
}

fn fast_cos(x : Double) -> Double {
  fast_sin(x + 1.5707963267948966)
}

fn f_idx(i : Int, j : Int, k : Int) -> Int {
  (k * SN_N + j) * SN_N + i
}

fn c_idx(i : Int, j : Int, k : Int) -> Int {
  (k * SN_CELLS + j) * SN_CELLS + i
}

fn min2d(a : Double, b : Double) -> Double {
  if a < b { a } else { b }
}

fn max2d(a : Double, b : Double) -> Double {
  if a > b { a } else { b }
}

fn abs_d(x : Double) -> Double {
  if x < 0.0 { -x } else { x }
}

fn sample_field(kind : Int) -> FixedArray[Double] {
  let field = FixedArray::make(SN_N * SN_N * SN_N, 0.0)
  let h = 2.4 / (SN_N - 1).to_double()
  for k = 0; k < SN_N; k = k + 1 {
    let z = -1.2 + k.to_double() * h
    for j = 0; j < SN_N; j = j + 1 {
      let y = -1.2 + j.to_double() * h
      for i = 0; i < SN_N; i = i + 1 {
        let x = -1.2 + i.to_double() * h
        let v = if kind == 0 {
          // Analytic sphere (for exact closed Euler characteristic V-E+F = 2 validation)
          (x * x + y * y + z * z).sqrt() - 0.78
        } else if kind == 1 {
          // Torus + twin metaballs smooth union
          let qx = (x * x + z * z).sqrt() - 0.56
          let d_tor = (qx * qx + y * y).sqrt() - 0.21
          let d1 = ((x - 0.35) * (x - 0.35) + (y - 0.25) * (y - 0.25) + z * z).sqrt() - 0.28
          let d2 = ((x + 0.35) * (x + 0.35) + (y + 0.22) * (y + 0.22) + z * z).sqrt() - 0.26
          min2d(d_tor, min2d(d1, d2))
        } else {
          // Gyroid minimal surface clipped by sphere
          let s = 4.6
          let g = fast_sin(s * x) * fast_cos(s * y) +
            fast_sin(s * y) * fast_cos(s * z) +
            fast_sin(s * z) * fast_cos(s * x)
          let shell = abs_d(g) - 0.42
          let sphere = (x * x + y * y + z * z).sqrt() - 0.92
          max2d(shell, sphere)
        }
        field[f_idx(i, j, k)] = v
      }
    }
  }
  field
}

/// Gibson (1998) Naive 3D Surface Nets extraction + quad-to-tri splitting + cell-clamped relaxation.
fn extract_surface_nets(field : FixedArray[Double], relax_iters : Int) -> SurfaceMesh {
  let mesh = SurfaceMesh::new()
  let cell_vert = FixedArray::make(SN_CELLS * SN_CELLS * SN_CELLS, -1)

  // Cube corner offsets (cx, cy, cz) for 0..8
  let cx : FixedArray[Int] = [0, 1, 0, 1, 0, 1, 0, 1]
  let cy : FixedArray[Int] = [0, 0, 1, 1, 0, 0, 1, 1]
  let cz : FixedArray[Int] = [0, 0, 0, 0, 1, 1, 1, 1]

  // 12 cube edges (u, v)
  let eu : FixedArray[Int] = [0, 2, 4, 6, 0, 1, 4, 5, 0, 1, 2, 3]
  let ev : FixedArray[Int] = [1, 3, 5, 7, 2, 3, 6, 7, 4, 5, 6, 7]

  let corner_vals = FixedArray::make(8, 0.0)

  // Pass 1: Place one dual vertex per sign-changing voxel cell
  for k = 0; k < SN_CELLS; k = k + 1 {
    for j = 0; j < SN_CELLS; j = j + 1 {
      for i = 0; i < SN_CELLS; i = i + 1 {
        let mut mask = 0
        for c = 0; c < 8; c = c + 1 {
          let val = field[f_idx(i + cx[c], j + cy[c], k + cz[c])]
          corner_vals[c] = val
          if val < 0.0 {
            mask = mask | (1 << c)
          }
        }
        if mask == 0 || mask == 255 {
          continue
        }

        let mut sx = 0.0
        let mut sy = 0.0
        let mut sz = 0.0
        let mut cross_cnt = 0
        for e = 0; e < 12; e = e + 1 {
          let u = eu[e]
          let v = ev[e]
          let vu = corner_vals[u]
          let vv = corner_vals[v]
          if (vu < 0.0) != (vv < 0.0) {
            let denom = vu - vv
            let t = if abs_d(denom) > 1.0e-12 { vu / denom } else { 0.5 }
            sx = sx + cx[u].to_double() + t * (cx[v] - cx[u]).to_double()
            sy = sy + cy[u].to_double() + t * (cy[v] - cy[u]).to_double()
            sz = sz + cz[u].to_double() + t * (cz[v] - cz[u]).to_double()
            cross_cnt = cross_cnt + 1
          }
        }

        if cross_cnt > 0 {
          let inv = 1.0 / cross_cnt.to_double()
          let vid = mesh.vx.length()
          mesh.vx.push(i.to_double() + sx * inv)
          mesh.vy.push(j.to_double() + sy * inv)
          mesh.vz.push(k.to_double() + sz * inv)
          mesh.cell_i.push(i)
          mesh.cell_j.push(j)
          mesh.cell_k.push(k)
          cell_vert[c_idx(i, j, k)] = vid
        }
      }
    }
  }

  // Pass 2: Emit quads for every sign-changing grid edge shared by 4 active cells
  for k = 1; k < SN_CELLS; k = k + 1 {
    for j = 1; j < SN_CELLS; j = j + 1 {
      for i = 1; i < SN_CELLS; i = i + 1 {
        let s0 = field[f_idx(i, j, k)] < 0.0

        // X-aligned edge (i,j,k)-(i+1,j,k)
        let sx = field[f_idx(i + 1, j, k)] < 0.0
        if s0 != sx {
          let a = cell_vert[c_idx(i, j - 1, k - 1)]
          let b = cell_vert[c_idx(i, j, k - 1)]
          let c = cell_vert[c_idx(i, j, k)]
          let d = cell_vert[c_idx(i, j - 1, k)]
          if a >= 0 && b >= 0 && c >= 0 && d >= 0 {
            if s0 {
              emit_quad(mesh, a, b, c, d)
            } else {
              emit_quad(mesh, a, d, c, b)
            }
          }
        }

        // Y-aligned edge (i,j,k)-(i,j+1,k)
        let sy = field[f_idx(i, j + 1, k)] < 0.0
        if s0 != sy {
          let a = cell_vert[c_idx(i - 1, j, k - 1)]
          let b = cell_vert[c_idx(i - 1, j, k)]
          let c = cell_vert[c_idx(i, j, k)]
          let d = cell_vert[c_idx(i, j, k - 1)]
          if a >= 0 && b >= 0 && c >= 0 && d >= 0 {
            if s0 {
              emit_quad(mesh, a, b, c, d)
            } else {
              emit_quad(mesh, a, d, c, b)
            }
          }
        }

        // Z-aligned edge (i,j,k)-(i,j,k+1)
        let sz = field[f_idx(i, j, k + 1)] < 0.0
        if s0 != sz {
          let a = cell_vert[c_idx(i - 1, j - 1, k)]
          let b = cell_vert[c_idx(i, j - 1, k)]
          let c = cell_vert[c_idx(i, j, k)]
          let d = cell_vert[c_idx(i - 1, j, k)]
          if a >= 0 && b >= 0 && c >= 0 && d >= 0 {
            if s0 {
              emit_quad(mesh, a, b, c, d)
            } else {
              emit_quad(mesh, a, d, c, b)
            }
          }
        }
      }
    }
  }

  // Pass 3: Cell-clamped Gibson Surface Nets relaxation over quad connectivity
  let nv = mesh.vx.length()
  let nq = mesh.quads.length() / 4
  let acc_x = FixedArray::make(nv, 0.0)
  let acc_y = FixedArray::make(nv, 0.0)
  let acc_z = FixedArray::make(nv, 0.0)
  let acc_cnt = FixedArray::make(nv, 0)

  for _it = 0; _it < relax_iters; _it = _it + 1 {
    acc_x.fill(0.0)
    acc_y.fill(0.0)
    acc_z.fill(0.0)
    acc_cnt.fill(0)

    for q = 0; q < nq; q = q + 1 {
      let q0 = mesh.quads[q * 4 + 0]
      let q1 = mesh.quads[q * 4 + 1]
      let q2 = mesh.quads[q * 4 + 2]
      let q3 = mesh.quads[q * 4 + 3]
      let qs : FixedArray[Int] = [q0, q1, q2, q3]
      for e = 0; e < 4; e = e + 1 {
        let u = qs[e]
        let v = qs[(e + 1) & 3]
        acc_x[u] = acc_x[u] + mesh.vx[v]
        acc_y[u] = acc_y[u] + mesh.vy[v]
        acc_z[u] = acc_z[u] + mesh.vz[v]
        acc_cnt[u] = acc_cnt[u] + 1
        acc_x[v] = acc_x[v] + mesh.vx[u]
        acc_y[v] = acc_y[v] + mesh.vy[u]
        acc_z[v] = acc_z[v] + mesh.vz[u]
        acc_cnt[v] = acc_cnt[v] + 1
      }
    }

    for v = 0; v < nv; v = v + 1 {
      if acc_cnt[v] > 0 {
        let inv = 1.0 / acc_cnt[v].to_double()
        let nx = 0.5 * mesh.vx[v] + 0.5 * (acc_x[v] * inv)
        let ny = 0.5 * mesh.vy[v] + 0.5 * (acc_y[v] * inv)
        let nz = 0.5 * mesh.vz[v] + 0.5 * (acc_z[v] * inv)
        let ci = mesh.cell_i[v].to_double()
        let cj = mesh.cell_j[v].to_double()
        let ck = mesh.cell_k[v].to_double()
        mesh.vx[v] = min2d(ci + 1.0, max2d(ci, nx))
        mesh.vy[v] = min2d(cj + 1.0, max2d(cj, ny))
        mesh.vz[v] = min2d(ck + 1.0, max2d(ck, nz))
      }
    }
  }

  // Pass 4: Split each quad into two triangles along shortest diagonal
  mesh.tris.clear()
  for q = 0; q < nq; q = q + 1 {
    let a = mesh.quads[q * 4 + 0]
    let b = mesh.quads[q * 4 + 1]
    let c = mesh.quads[q * 4 + 2]
    let d = mesh.quads[q * 4 + 3]
    let dac2 = dist2(mesh, a, c)
    let dbd2 = dist2(mesh, b, d)
    if dac2 <= dbd2 {
      mesh.tris.push(a)
      mesh.tris.push(b)
      mesh.tris.push(c)
      mesh.tris.push(a)
      mesh.tris.push(c)
      mesh.tris.push(d)
    } else {
      mesh.tris.push(b)
      mesh.tris.push(c)
      mesh.tris.push(d)
      mesh.tris.push(b)
      mesh.tris.push(d)
      mesh.tris.push(a)
    }
  }

  mesh
}

fn emit_quad(mesh : SurfaceMesh, a : Int, b : Int, c : Int, d : Int) -> Unit {
  mesh.quads.push(a)
  mesh.quads.push(b)
  mesh.quads.push(c)
  mesh.quads.push(d)
}

fn dist2(mesh : SurfaceMesh, u : Int, v : Int) -> Double {
  let dx = mesh.vx[u] - mesh.vx[v]
  let dy = mesh.vy[u] - mesh.vy[v]
  let dz = mesh.vz[u] - mesh.vz[v]
  dx * dx + dy * dy + dz * dz
}

fn mesh_surface_area(mesh : SurfaceMesh) -> Double {
  let nt = mesh.tris.length() / 3
  let mut area = 0.0
  for t = 0; t < nt; t = t + 1 {
    let a = mesh.tris[t * 3 + 0]
    let b = mesh.tris[t * 3 + 1]
    let c = mesh.tris[t * 3 + 2]
    let ux = mesh.vx[b] - mesh.vx[a]
    let uy = mesh.vy[b] - mesh.vy[a]
    let uz = mesh.vz[b] - mesh.vz[a]
    let vx = mesh.vx[c] - mesh.vx[a]
    let vy = mesh.vy[c] - mesh.vy[a]
    let vz = mesh.vz[c] - mesh.vz[a]
    let cx = uy * vz - uz * vy
    let cy = uz * vx - ux * vz
    let cz = ux * vy - uy * vx
    area = area + 0.5 * (cx * cx + cy * cy + cz * cz).sqrt()
  }
  area
}
