// Exact Catmull-Clark Limit Surface Positions, Tangents, and Normals

pub struct LimitSample {
  pos : Vec3
  normal : Vec3
  valence : Int
}

fn gather_ring_verts(
  start : CCHalfEdge,
  cur : CCHalfEdge,
  depth : Int,
  edge_pts : Array[Vec3],
  diag_pts : Array[Vec3],
) -> Unit {
  if depth > 64 {
    return
  }
  edge_pts.push(cur.next.unwrap().vert.pos)
  diag_pts.push(cur.next.unwrap().next.unwrap().vert.pos)
  match cur.prev.unwrap().twin {
    Some(tw) =>
      if tw.id != start.id {
        gather_ring_verts(start, tw, depth + 1, edge_pts, diag_pts)
      }
    None => ()
  }
}

pub fn evaluate_limit_samples(mesh : CCMesh) -> Array[LimitSample] {
  let out : Array[LimitSample] = Array(capacity=mesh.verts.length())
  let edge_pts : Array[Vec3] = Array(capacity=16)
  let diag_pts : Array[Vec3] = Array(capacity=16)

  for vi = 0; vi < mesh.verts.length(); vi = vi + 1 {
    let v = mesh.verts[vi]
    edge_pts.clear()
    diag_pts.clear()
    match v.edge {
      Some(start) => gather_ring_verts(start, start, 0, edge_pts, diag_pts)
      None => ()
    }
    let n = edge_pts.length()
    if n < 3 || v.is_boundary {
      out.push({
        pos: v.pos,
        normal: Vec3::new(0.0, 0.0, 1.0),
        valence: n,
      })
      continue
    }

    let nf = n.to_double()
    // Exact Halin/Catmull-Clark limit position stencil:
    // V_inf = (n^2 * V + 4 * sum(E_i) + sum(D_i)) / (n * (n + 5))
    let mut sum_e = Vec3::new(0.0, 0.0, 0.0)
    let mut sum_d = Vec3::new(0.0, 0.0, 0.0)
    for k = 0; k < n; k = k + 1 {
      sum_e = sum_e.add(edge_pts[k])
      sum_d = sum_d.add(diag_pts[k])
    }
    let limit_pos = v.pos
      .scale(nf * nf)
      .add(sum_e.scale(4.0))
      .add(sum_d)
      .scale(1.0 / (nf * (nf + 5.0)))

    // Exact tangent masks t1, t2 using trigonometric eigenbasis
    let two_pi = 2.0 * @math.PI
    let a = 1.0 + 2.0 / nf * @math.cos(two_pi / nf)
    let mut t1 = Vec3::new(0.0, 0.0, 0.0)
    let mut t2 = Vec3::new(0.0, 0.0, 0.0)
    for k = 0; k < n; k = k + 1 {
      let ang_e = two_pi * k.to_double() / nf
      let ang_d = two_pi * (k.to_double() + 0.5) / nf
      let c_e = @math.cos(ang_e)
      let s_e = @math.sin(ang_e)
      let c_d = @math.cos(ang_d)
      let s_d = @math.sin(ang_d)
      let w_e = a
      let w_d = 1.0 / (4.0 + nf - 1.0)
      t1 = t1.add(edge_pts[k].scale(w_e * c_e)).add(diag_pts[k].scale(w_d * c_d))
      t2 = t2.add(edge_pts[k].scale(w_e * s_e)).add(diag_pts[k].scale(w_d * s_d))
    }

    let nrm = t1.cross(t2)
    let len = nrm.norm()
    let unit_nrm = if len > 1.0e-15 {
      nrm.scale(1.0 / len)
    } else {
      Vec3::new(0.0, 0.0, 1.0)
    }
    out.push({ pos: limit_pos, normal: unit_nrm, valence: n })
  }
  out
}

pub fn mesh_signed_volume(mesh : CCMesh) -> Double {
  let mut vol6 = 0.0
  for fi = 0; fi < mesh.faces.length(); fi = fi + 1 {
    let f = mesh.faces[fi]
    let e0 = f.edge.unwrap()
    let p0 = e0.vert.pos
    let mut cur = e0.next.unwrap()
    for _k = 1; _k < f.degree - 1; _k = _k + 1 {
      let p1 = cur.vert.pos
      let p2 = cur.next.unwrap().vert.pos
      vol6 += p0.dot(p1.cross(p2))
      cur = cur.next.unwrap()
    }
  }
  vol6 / 6.0
}

pub fn mesh_surface_area(mesh : CCMesh) -> Double {
  let mut area = 0.0
  for fi = 0; fi < mesh.faces.length(); fi = fi + 1 {
    let f = mesh.faces[fi]
    let e0 = f.edge.unwrap()
    let p0 = e0.vert.pos
    let mut cur = e0.next.unwrap()
    for _k = 1; _k < f.degree - 1; _k = _k + 1 {
      let p1 = cur.vert.pos
      let p2 = cur.next.unwrap().vert.pos
      area += 0.5 * p1.sub(p0).cross(p2.sub(p0)).norm()
      cur = cur.next.unwrap()
    }
  }
  area
}
