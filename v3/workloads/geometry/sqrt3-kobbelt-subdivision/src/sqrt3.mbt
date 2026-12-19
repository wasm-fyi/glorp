/// Tail-recursive 1-ring neighbor sum around vertex v.
fn ring_sum_tail(
  start : HalfEdge3,
  cur : HalfEdge3,
  sx : Double,
  sy : Double,
  sz : Double,
  deg : Int,
) -> (Double, Double, Double, Int) {
  let nb = he3_next(cur).origin
  let nsx = sx + nb.x
  let nsy = sy + nb.y
  let nsz = sz + nb.z
  let ndeg = deg + 1
  if ndeg > 64 {
    return (nsx, nsy, nsz, ndeg)
  }
  match he3_prev(cur).twin {
    Some(nxt) =>
      if nxt.id == start.id {
        (nsx, nsy, nsz, ndeg)
      } else {
        ring_sum_tail(start, nxt, nsx, nsy, nsz, ndeg)
      }
    None => (nsx, nsy, nsz, ndeg)
  }
}

fn flip_halfedge3(e : HalfEdge3) -> Unit {
  let et = match e.twin {
    Some(t) => t
    None => return
  }
  let f_l = match e.face {
    Some(f) => f
    None => return
  }
  let f_r = match et.face {
    Some(f) => f
    None => return
  }
  let e1 = he3_next(e)
  let e2 = he3_next(e1)
  let et1 = he3_next(et)
  let et2 = he3_next(et1)

  let c = e2.origin
  let d = et2.origin

  e.origin = c
  et.origin = d
  e.is_orig = false
  et.is_orig = false

  link_tri3(f_l, e, et2, e1)
  link_tri3(f_r, et, e2, et1)
}

/// One full Kobbelt sqrt(3) subdivision step:
/// 1. Compute smoothed original vertex positions with alpha_n = (4 - 2*cos(2*pi/n))/9
/// 2. Insert face centroids (1-to-3 split) using original positions
/// 3. Apply smoothed positions to old vertices
/// 4. Flip all original interior edges (30-degree mesh rotation)
pub fn kobbelt_sqrt3_step(mesh : SubdivMesh) -> Unit {
  let orig_verts_count = mesh.verts.length()
  let orig_edges_count = mesh.edges.length()
  let orig_faces_count = mesh.faces.length()

  // 1. Precompute smoothed positions for original vertices
  for i = 0; i < orig_verts_count; i = i + 1 {
    let v = mesh.verts[i]
    match v.he {
      Some(start) => {
        let (sx, sy, sz, n) = ring_sum_tail(start, start, 0.0, 0.0, 0.0, 0)
        if n >= 3 {
          let nf = n.to_double()
          let alpha = (4.0 - 2.0 * @math.cos(2.0 * @math.PI / nf)) / 9.0
          let w_self = 1.0 - alpha
          let w_nb = alpha / nf
          v.sx = w_self * v.x + w_nb * sx
          v.sy = w_self * v.y + w_nb * sy
          v.sz = w_self * v.z + w_nb * sz
        } else {
          v.sx = v.x
          v.sy = v.y
          v.sz = v.z
        }
      }
      None => ()
    }
  }

  // 2. Mark original edges
  for i = 0; i < orig_edges_count; i = i + 1 {
    mesh.edges[i].is_orig = true
  }

  // 3. Split each original face 1-to-3 around its centroid
  for i = 0; i < orig_faces_count; i = i + 1 {
    let f0 = mesh.faces[i]
    let e0 = f3_edge(f0)
    let e1 = he3_next(e0)
    let e2 = he3_next(e1)
    let v0 = e0.origin
    let v1 = e1.origin
    let v2 = e2.origin

    let cx = (v0.x + v1.x + v2.x) / 3.0
    let cy = (v0.y + v1.y + v2.y) / 3.0
    let cz = (v0.z + v1.z + v2.z) / 3.0

    let vc : Vert3 = {
      id: mesh.verts.length(),
      x: cx,
      y: cy,
      z: cz,
      sx: cx,
      sy: cy,
      sz: cz,
      he: None,
    }
    mesh.verts.push(vc)

    let f1 : Face3 = { id: mesh.faces.length(), edge: None }
    mesh.faces.push(f1)
    let f2 : Face3 = { id: mesh.faces.length(), edge: None }
    mesh.faces.push(f2)

    let s01 : HalfEdge3 = {
      id: mesh.edges.length(),
      origin: v1,
      next: None,
      prev: None,
      twin: None,
      face: Some(f0),
      is_orig: false,
    }
    mesh.edges.push(s01)
    let s02 : HalfEdge3 = {
      id: mesh.edges.length(),
      origin: vc,
      next: None,
      prev: None,
      twin: None,
      face: Some(f0),
      is_orig: false,
    }
    mesh.edges.push(s02)
    let s11 : HalfEdge3 = {
      id: mesh.edges.length(),
      origin: v2,
      next: None,
      prev: None,
      twin: None,
      face: Some(f1),
      is_orig: false,
    }
    mesh.edges.push(s11)
    let s12 : HalfEdge3 = {
      id: mesh.edges.length(),
      origin: vc,
      next: None,
      prev: None,
      twin: None,
      face: Some(f1),
      is_orig: false,
    }
    mesh.edges.push(s12)
    let s21 : HalfEdge3 = {
      id: mesh.edges.length(),
      origin: v0,
      next: None,
      prev: None,
      twin: None,
      face: Some(f2),
      is_orig: false,
    }
    mesh.edges.push(s21)
    let s22 : HalfEdge3 = {
      id: mesh.edges.length(),
      origin: vc,
      next: None,
      prev: None,
      twin: None,
      face: Some(f2),
      is_orig: false,
    }
    mesh.edges.push(s22)

    s01.twin = Some(s12)
    s12.twin = Some(s01)
    s11.twin = Some(s22)
    s22.twin = Some(s11)
    s21.twin = Some(s02)
    s02.twin = Some(s21)

    vc.he = Some(s02)

    link_tri3(f0, e0, s01, s02)
    link_tri3(f1, e1, s11, s12)
    link_tri3(f2, e2, s21, s22)
  }

  // 4. Commit smoothed positions to original vertices
  for i = 0; i < orig_verts_count; i = i + 1 {
    let v = mesh.verts[i]
    v.x = v.sx
    v.y = v.sy
    v.z = v.sz
  }

  // 5. Flip all original edges (30-degree isotropic rotation)
  for i = 0; i < orig_edges_count; i = i + 1 {
    let e = mesh.edges[i]
    if !e.is_orig {
      continue
    }
    match e.twin {
      Some(t) => if e.id < t.id { flip_halfedge3(e) }
      None => ()
    }
  }

  mesh.refresh_vertex_he()
}

pub fn mesh_volume_and_area(mesh : SubdivMesh) -> (Double, Double) {
  let mut vol6 = 0.0
  let mut area2 = 0.0
  for i = 0; i < mesh.faces.length(); i = i + 1 {
    let f = mesh.faces[i]
    let e0 = f3_edge(f)
    let e1 = he3_next(e0)
    let e2 = he3_next(e1)
    let a = e0.origin
    let b = e1.origin
    let c = e2.origin
    // Signed volume * 6 = a . (b x c)
    let cx = b.y * c.z - b.z * c.y
    let cy = b.z * c.x - b.x * c.z
    let cz = b.x * c.y - b.y * c.x
    vol6 += a.x * cx + a.y * cy + a.z * cz
    // Area * 2 = |(b - a) x (c - a)|
    let abx = b.x - a.x
    let aby = b.y - a.y
    let abz = b.z - a.z
    let acx = c.x - a.x
    let acy = c.y - a.y
    let acz = c.z - a.z
    let nx = aby * acz - abz * acy
    let ny = abz * acx - abx * acz
    let nz = abx * acy - aby * acx
    area2 += (nx * nx + ny * ny + nz * nz).sqrt()
  }
  (vol6 / 6.0, 0.5 * area2)
}
