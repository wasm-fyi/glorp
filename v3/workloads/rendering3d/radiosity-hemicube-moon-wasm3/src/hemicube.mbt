// Cohen & Greenberg (1985) 5-Face Hemicube Delta Form-Factor Engine.
// Features exact analytical top/side delta form-factor tables (normalized to sum = 1.0),
// 3D Sutherland-Hodgman frustum clipping onto all 5 hemicube faces (+Z, +X, -X, +Y, -Y),
// and perspective 1/z item-buffer triangle rasterization.

const HC_N : Int = 32
const HC_HALF : Int = 16
const HC_TOP_LEN : Int = 1024 // 32 * 32
const HC_SIDE_LEN : Int = 512 // 32 * 16
const HC_TOTAL_PIX : Int = 3072 // 1024 + 4 * 512

priv struct Hemicube {
  df_top : FixedArray[Double]
  df_side : FixedArray[Double]
  zbuf : FixedArray[Double]
  idbuf : FixedArray[Int]
  // Reusable polygon clipping ping-pong buffers (zero heap allocations per patch)
  poly_a : FixedArray[Vec3]
  poly_b : FixedArray[Vec3]
  // Reusable form-factor accumulator per shooting pass
  ff : FixedArray[Double]
}

fn Hemicube::new(num_patches : Int) -> Hemicube {
  let df_top = FixedArray::make(HC_TOP_LEN, 0.0)
  let df_side = FixedArray::make(HC_SIDE_LEN, 0.0)
  let zbuf = FixedArray::make(HC_TOTAL_PIX, 0.0)
  let idbuf = FixedArray::make(HC_TOTAL_PIX, -1)
  let poly_a = FixedArray::make(16, Vec3::zero())
  let poly_b = FixedArray::make(16, Vec3::zero())
  let ff = FixedArray::make(num_patches, 0.0)

  let step = 2.0 / HC_N.to_double()
  let da = step * step
  let mut sum_df = 0.0

  // Top face: x in [-1, 1], y in [-1, 1]
  // dF_top = dA / (pi * (x^2 + y^2 + 1)^2)
  for iy = 0; iy < HC_N; iy = iy + 1 {
    let y = -1.0 + (iy.to_double() + 0.5) * step
    for ix = 0; ix < HC_N; ix = ix + 1 {
      let x = -1.0 + (ix.to_double() + 0.5) * step
      let denom = x * x + y * y + 1.0
      let df = da / (PI * denom * denom)
      df_top[iy * HC_N + ix] = df
      sum_df = sum_df + df
    }
  }

  // Side faces (4 identical): u in [-1, 1], v in [0, 1] (upper hemisphere above tangent plane)
  // dF_side = v * dA / (pi * (u^2 + v^2 + 1)^2)
  for iv = 0; iv < HC_HALF; iv = iv + 1 {
    let v = (iv.to_double() + 0.5) * step
    for iu = 0; iu < HC_N; iu = iu + 1 {
      let u = -1.0 + (iu.to_double() + 0.5) * step
      let denom = u * u + v * v + 1.0
      let df = v * da / (PI * denom * denom)
      df_side[iv * HC_N + iu] = df
      sum_df = sum_df + 4.0 * df
    }
  }

  // Normalize exact discrete sum over all 5 faces to unity
  let norm = 1.0 / sum_df
  for i = 0; i < HC_TOP_LEN; i = i + 1 {
    df_top[i] = df_top[i] * norm
  }
  for i = 0; i < HC_SIDE_LEN; i = i + 1 {
    df_side[i] = df_side[i] * norm
  }

  { df_top, df_side, zbuf, idbuf, poly_a, poly_b, ff }
}

fn Hemicube::clear(self : Hemicube) -> Unit {
  for i = 0; i < HC_TOTAL_PIX; i = i + 1 {
    self.zbuf[i] = 0.0
    self.idbuf[i] = -1
  }
}

/// Evaluate signed distance to clip plane `plane_id` in hemicube face view space:
/// 0: z >= 1e-4 (near)
/// 1: x + z >= 0 (left)
/// 2: z - x >= 0 (right)
/// 3: y + z >= 0 (bottom, top face) or y >= 0 (horizon, side faces)
/// 4: z - y >= 0 (top)
fn plane_dist(p : Vec3, plane_id : Int, is_side : Bool) -> Double {
  if plane_id == 0 {
    p.z - 1.0e-4
  } else if plane_id == 1 {
    p.x + p.z
  } else if plane_id == 2 {
    p.z - p.x
  } else if plane_id == 3 {
    if is_side {
      p.y
    } else {
      p.y + p.z
    }
  } else {
    p.z - p.y
  }
}

/// Sutherland-Hodgman clip against one half-space. Returns output vertex count.
fn clip_against_plane(
  src : FixedArray[Vec3],
  src_n : Int,
  dst : FixedArray[Vec3],
  plane_id : Int,
  is_side : Bool
) -> Int {
  if src_n == 0 {
    return 0
  }
  let mut out_n = 0
  let mut prev = src[src_n - 1]
  let mut prev_d = plane_dist(prev, plane_id, is_side)
  let mut prev_in = prev_d >= 0.0

  for i = 0; i < src_n; i = i + 1 {
    let curr = src[i]
    let curr_d = plane_dist(curr, plane_id, is_side)
    let curr_in = curr_d >= 0.0

    if curr_in != prev_in {
      let denom = prev_d - curr_d
      let t = if denom.abs() > 1.0e-15 { prev_d / denom } else { 0.5 }
      if out_n < 16 {
        dst[out_n] = prev.lerp(curr, clamp_d(t, 0.0, 1.0))
        out_n = out_n + 1
      }
    }
    if curr_in && out_n < 16 {
      dst[out_n] = curr
      out_n = out_n + 1
    }

    prev = curr
    prev_d = curr_d
    prev_in = curr_in
  }
  out_n
}

/// Transform a point from shooter tangent space `(lx, ly, lz)` (where +lz = normal)
/// into view space `(vx, vy, vz)` of hemicube face `face` (0=Top +Z, 1=+X, 2=-X, 3=+Y, 4=-Y).
fn orient_for_face(p : Vec3, face : Int) -> Vec3 {
  if face == 0 {
    // Top face looking along +Z
    p
  } else if face == 1 {
    // +X side face: depth = +x, horiz u = -y, vert v = +z
    Vec3::new(-p.y, p.z, p.x)
  } else if face == 2 {
    // -X side face: depth = -x, horiz u = +y, vert v = +z
    Vec3::new(p.y, p.z, -p.x)
  } else if face == 3 {
    // +Y side face: depth = +y, horiz u = +x, vert v = +z
    Vec3::new(p.x, p.z, p.y)
  } else {
    // -Y side face: depth = -y, horiz u = -x, vert v = +z
    Vec3::new(-p.x, p.z, -p.y)
  }
}

fn edge_fn(ax : Double, ay : Double, bx : Double, by : Double, px : Double, py : Double) -> Double {
  (px - ax) * (by - ay) - (py - ay) * (bx - ax)
}

/// Rasterize one 2D projected triangle onto hemicube face buffer `[base .. base + w*h)`
/// using perspective 1/z interpolation (greater inv_z = closer to shooting patch).
fn rasterize_tri(
  zbuf : FixedArray[Double],
  idbuf : FixedArray[Int],
  base : Int,
  width : Int,
  height : Int,
  x0 : Double,
  y0 : Double,
  iz0 : Double,
  x1 : Double,
  y1 : Double,
  iz1 : Double,
  x2 : Double,
  y2 : Double,
  iz2 : Double,
  patch_id : Int
) -> Unit {
  let mut area = edge_fn(x0, y0, x1, y1, x2, y2)
  if area.abs() < 1.0e-9 {
    return
  }
  let ax = x0
  let ay = y0
  let aiz = iz0
  let mut bx = x1
  let mut by = y1
  let mut biz = iz1
  let mut cx = x2
  let mut cy = y2
  let mut ciz = iz2
  // Ensure positive signed area (counter-clockwise in pixel coords)
  if area < 0.0 {
    area = -area
    let tx = bx
    let ty = by
    let tiz = biz
    bx = cx
    by = cy
    biz = ciz
    cx = tx
    cy = ty
    ciz = tiz
  }
  let inv_area = 1.0 / area

  let min_xf = if ax < bx {
    if ax < cx { ax } else { cx }
  } else if bx < cx {
    bx
  } else {
    cx
  }
  let max_xf = if ax > bx {
    if ax > cx { ax } else { cx }
  } else if bx > cx {
    bx
  } else {
    cx
  }
  let min_yf = if ay < by {
    if ay < cy { ay } else { cy }
  } else if by < cy {
    by
  } else {
    cy
  }
  let max_yf = if ay > by {
    if ay > cy { ay } else { cy }
  } else if by > cy {
    by
  } else {
    cy
  }

  let x_lo = max_i(0, min_xf.to_int())
  let x_hi = min_i(width - 1, max_xf.to_int())
  let y_lo = max_i(0, min_yf.to_int())
  let y_hi = min_i(height - 1, max_yf.to_int())

  for py = y_lo; py <= y_hi; py = py + 1 {
    let sy = py.to_double() + 0.5
    let row = base + py * width
    for px = x_lo; px <= x_hi; px = px + 1 {
      let sx = px.to_double() + 0.5
      let w0 = edge_fn(bx, by, cx, cy, sx, sy)
      if w0 < -1.0e-7 {
        continue
      }
      let w1 = edge_fn(cx, cy, ax, ay, sx, sy)
      if w1 < -1.0e-7 {
        continue
      }
      let w2 = edge_fn(ax, ay, bx, by, sx, sy)
      if w2 < -1.0e-7 {
        continue
      }
      let inv_z = (w0 * aiz + w1 * biz + w2 * ciz) * inv_area
      let idx = row + px
      if inv_z > zbuf[idx] {
        zbuf[idx] = inv_z
        idbuf[idx] = patch_id
      }
    }
  }
}

/// Project all visible receiver patches onto the 5 hemicube faces of `shooter_idx`
/// and integrate form factors `F_{shooter -> j}` into `self.ff[j]`.
/// Returns total integrated form-factor sum (for physical sanity verification).
fn Hemicube::compute_form_factors(
  self : Hemicube,
  mesh : RadiosityMesh,
  shooter_idx : Int
) -> Double {
  self.clear()
  let patches = mesh.patches
  let n_patches = patches.length()
  for i = 0; i < n_patches; i = i + 1 {
    self.ff[i] = 0.0
  }

  let shooter = patches[shooter_idx]
  let origin = shooter.center.add(shooter.normal.scale(1.0e-4))
  let (tangent, bitangent) = make_tangent_basis(shooter.normal)
  let normal = shooter.normal

  let half_w = HC_N.to_double() * 0.5
  let side_h = HC_HALF.to_double()

  for j = 0; j < n_patches; j = j + 1 {
    if j == shooter_idx {
      continue
    }
    let recv = patches[j]
    // Backface cull: receiver patch must face the shooting origin
    if recv.normal.dot(origin.sub(recv.center)) <= 1.0e-6 {
      continue
    }

    // Transform 4 quad vertices into shooter local tangent space (lx, ly, lz)
    let d0 = recv.v0.sub(origin)
    let d1 = recv.v1.sub(origin)
    let d2 = recv.v2.sub(origin)
    let d3 = recv.v3.sub(origin)

    let l0 = Vec3::new(d0.dot(tangent), d0.dot(bitangent), d0.dot(normal))
    let l1 = Vec3::new(d1.dot(tangent), d1.dot(bitangent), d1.dot(normal))
    let l2 = Vec3::new(d2.dot(tangent), d2.dot(bitangent), d2.dot(normal))
    let l3 = Vec3::new(d3.dot(tangent), d3.dot(bitangent), d3.dot(normal))

    // Reject if entire patch lies behind shooter's horizon (lz <= 0)
    if l0.z <= 1.0e-5 && l1.z <= 1.0e-5 && l2.z <= 1.0e-5 && l3.z <= 1.0e-5 {
      continue
    }

    // Project onto each of the 5 hemicube faces
    for face = 0; face < 5; face = face + 1 {
      let is_side = face > 0
      self.poly_a[0] = orient_for_face(l0, face)
      self.poly_a[1] = orient_for_face(l1, face)
      self.poly_a[2] = orient_for_face(l2, face)
      self.poly_a[3] = orient_for_face(l3, face)

      // Quick depth reject before 5-plane Sutherland-Hodgman clip
      if self.poly_a[0].z <= 1.0e-5 &&
        self.poly_a[1].z <= 1.0e-5 &&
        self.poly_a[2].z <= 1.0e-5 &&
        self.poly_a[3].z <= 1.0e-5 {
        continue
      }

      let n1 = clip_against_plane(self.poly_a, 4, self.poly_b, 0, is_side)
      if n1 < 3 {
        continue
      }
      let n2 = clip_against_plane(self.poly_b, n1, self.poly_a, 1, is_side)
      if n2 < 3 {
        continue
      }
      let n3 = clip_against_plane(self.poly_a, n2, self.poly_b, 2, is_side)
      if n3 < 3 {
        continue
      }
      let n4 = clip_against_plane(self.poly_b, n3, self.poly_a, 3, is_side)
      if n4 < 3 {
        continue
      }
      let nv = clip_against_plane(self.poly_a, n4, self.poly_b, 4, is_side)
      if nv < 3 {
        continue
      }

      let base = if face == 0 {
        0
      } else {
        HC_TOP_LEN + (face - 1) * HC_SIDE_LEN
      }
      let height = if face == 0 { HC_N } else { HC_HALF }

      // Perspective divide and triangle-fan rasterization
      let v0 = self.poly_b[0]
      let iz0 = 1.0 / v0.z
      let px0 = (v0.x * iz0 + 1.0) * half_w
      let py0 = if is_side {
        v0.y * iz0 * side_h
      } else {
        (v0.y * iz0 + 1.0) * half_w
      }

      for k = 1; k + 1 < nv; k = k + 1 {
        let va = self.poly_b[k]
        let vb = self.poly_b[k + 1]
        let iza = 1.0 / va.z
        let izb = 1.0 / vb.z
        let pxa = (va.x * iza + 1.0) * half_w
        let pxb = (vb.x * izb + 1.0) * half_w
        let pya = if is_side {
          va.y * iza * side_h
        } else {
          (va.y * iza + 1.0) * half_w
        }
        let pyb = if is_side {
          vb.y * izb * side_h
        } else {
          (vb.y * izb + 1.0) * half_w
        }
        rasterize_tri(
          self.zbuf,
          self.idbuf,
          base,
          HC_N,
          height,
          px0,
          py0,
          iz0,
          pxa,
          pya,
          iza,
          pxb,
          pyb,
          izb,
          j,
        )
      }
    }
  }

  // Integrate delta form factors over all 5 hemicube faces
  let mut ff_sum = 0.0
  for i = 0; i < HC_TOP_LEN; i = i + 1 {
    let pid = self.idbuf[i]
    if pid >= 0 {
      let df = self.df_top[i]
      self.ff[pid] = self.ff[pid] + df
      ff_sum = ff_sum + df
    }
  }
  for face = 0; face < 4; face = face + 1 {
    let base = HC_TOP_LEN + face * HC_SIDE_LEN
    for i = 0; i < HC_SIDE_LEN; i = i + 1 {
      let pid = self.idbuf[base + i]
      if pid >= 0 {
        let df = self.df_side[i]
        self.ff[pid] = self.ff[pid] + df
        ff_sum = ff_sum + df
      }
    }
  }
  ff_sum
}
