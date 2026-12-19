// Catmull-Clark subdivision with DeRose-Kass-Truong (1998) semi-sharp edge creases
// and boundary Loop-style crease stencils.

fn subdivide_catmull_clark(mesh : HalfEdgeMesh) -> HalfEdgeMesh {
  let nf = mesh.faces.length()
  let ne = mesh.edges.length()
  let nv = mesh.verts.length()

  // 1. Face points: centroid of each face's vertices
  let face_pts : Array[Vec3] = Array::makei(nf, fn(f_idx) {
    let f = mesh.faces[f_idx]
    let mut sum = Vec3::zero()
    let mut cur = f.half_edge
    for _k = 0; _k < f.degree; _k = _k + 1 {
      let v_id = mesh.half_edges[cur].origin
      sum = sum.add(mesh.verts[v_id].pos)
      cur = mesh.half_edges[cur].next
    }
    sum.scale(1.0 / f.degree.to_double())
  })

  // 2. Edge points & midpoints (smooth / sharp / semi-sharp interpolation)
  let edge_pts : Array[Vec3] = Array::make(ne, Vec3::zero())
  let edge_mids : Array[Vec3] = Array::make(ne, Vec3::zero())
  for e_idx = 0; e_idx < ne; e_idx = e_idx + 1 {
    let e = mesh.edges[e_idx]
    let he0 = mesh.half_edges[e.he0]
    let p0 = mesh.verts[he0.origin].pos
    let p1 = mesh.verts[he0.dest].pos
    let mid = p0.add(p1).scale(0.5)
    edge_mids[e_idx] = mid

    if e.is_boundary || e.sharpness >= 1.0 {
      edge_pts[e_idx] = mid
    } else {
      let he1 = mesh.half_edges[e.he1]
      let f0 = face_pts[he0.face]
      let f1 = face_pts[he1.face]
      let smooth = p0.add(p1).add(f0).add(f1).scale(0.25)
      if e.sharpness <= 0.0 {
        edge_pts[e_idx] = smooth
      } else {
        edge_pts[e_idx] = smooth.lerp(mid, e.sharpness)
      }
    }
  }

  // 3. Vertex points (smooth Catmull-Clark, boundary crease, semi-sharp crease, corner)
  let vert_pts : Array[Vec3] = Array::make(nv, Vec3::zero())
  for v_idx = 0; v_idx < nv; v_idx = v_idx + 1 {
    let p = mesh.verts[v_idx].pos
    let (star, is_bnd) = mesh.vertex_star(v_idx)
    if star.length() == 0 {
      vert_pts[v_idx] = p
      continue
    }

    if is_bnd {
      // Boundary vertex: (v_prev + 6 * v + v_next) / 8, or corner if > 0 interior sharp edges
      let first_he = star[0]
      let last_he = star[star.length() - 1]
      let prev_bnd_v = mesh.half_edges[mesh.half_edges[first_he].prev].origin
      let next_bnd_v = mesh.half_edges[last_he].dest
      let p_prev = mesh.verts[prev_bnd_v].pos
      let p_next = mesh.verts[next_bnd_v].pos

      let mut interior_sharp = 0
      for k = 0; k < star.length(); k = k + 1 {
        let eid = mesh.half_edges[star[k]].edge
        if !mesh.edges[eid].is_boundary && mesh.edges[eid].sharpness >= 1.0 {
          interior_sharp = interior_sharp + 1
        }
      }
      if interior_sharp >= 1 {
        vert_pts[v_idx] = p
      } else {
        vert_pts[v_idx] = p_prev.add(p.scale(6.0)).add(p_next).scale(0.125)
      }
      continue
    }

    // Interior vertex: compute smooth Catmull-Clark target (Q + 2R + (n - 3)P) / n
    let n = star.length()
    let n_d = n.to_double()
    let mut sum_f = Vec3::zero()
    let mut sum_r = Vec3::zero()

    let mut sharp_count = 0
    let mut sharp_sum = 0.0
    let mut sharp_n0 = Vec3::zero()
    let mut sharp_n1 = Vec3::zero()

    for k = 0; k < n; k = k + 1 {
      let he_id = star[k]
      let he = mesh.half_edges[he_id]
      sum_f = sum_f.add(face_pts[he.face])
      sum_r = sum_r.add(edge_mids[he.edge])

      let s = mesh.edges[he.edge].sharpness
      if s > 0.0 {
        if sharp_count == 0 {
          sharp_n0 = mesh.verts[he.dest].pos
        } else if sharp_count == 1 {
          sharp_n1 = mesh.verts[he.dest].pos
        }
        sharp_count = sharp_count + 1
        sharp_sum = sharp_sum + min_d(s, 1.0)
      }
    }

    let q_avg = sum_f.scale(1.0 / n_d)
    let r_avg = sum_r.scale(1.0 / n_d)
    let v_smooth = q_avg.add(r_avg.scale(2.0)).add(p.scale(n_d - 3.0)).scale(1.0 / n_d)

    if sharp_count <= 1 {
      // Smooth or dart vertex
      vert_pts[v_idx] = v_smooth
    } else if sharp_count == 2 {
      // Crease vertex: blend smooth and crease rule by average sharpness
      let s_avg = clamp_d(0.5 * sharp_sum, 0.0, 1.0)
      let v_crease = sharp_n0.add(p.scale(6.0)).add(sharp_n1).scale(0.125)
      vert_pts[v_idx] = v_smooth.lerp(v_crease, s_avg)
    } else {
      // Corner vertex (>= 3 sharp incident edges)
      let s_avg = clamp_d(sharp_sum / sharp_count.to_double(), 0.0, 1.0)
      vert_pts[v_idx] = v_smooth.lerp(p, s_avg)
    }
  }

  // 4. Assemble subdivided vertex array: [vert_pts..., edge_pts..., face_pts...]
  let new_positions : Array[Vec3] = []
  for i = 0; i < nv; i = i + 1 {
    new_positions.push(vert_pts[i])
  }
  let edge_base = nv
  for i = 0; i < ne; i = i + 1 {
    new_positions.push(edge_pts[i])
  }
  let face_base = nv + ne
  for i = 0; i < nf; i = i + 1 {
    new_positions.push(face_pts[i])
  }

  // 5. Propagate edge crease sharpness (child_s = max(0.0, s - 1.0)) onto split sub-edges
  let new_creases : Array[EdgeCrease] = []
  for e_idx = 0; e_idx < ne; e_idx = e_idx + 1 {
    let s = mesh.edges[e_idx].sharpness
    let child_s = max_d(0.0, s - 1.0)
    if child_s > 0.0 {
      let he0 = mesh.half_edges[mesh.edges[e_idx].he0]
      let ev = edge_base + e_idx
      new_creases.push({ v0: he0.origin, v1: ev, sharpness: child_s })
      new_creases.push({ v0: ev, v1: he0.dest, sharpness: child_s })
    }
  }

  // 6. Split each degree-d face into d quads
  let new_faces : Array[Array[Int]] = []
  for f_idx = 0; f_idx < nf; f_idx = f_idx + 1 {
    let f = mesh.faces[f_idx]
    let fv = face_base + f_idx
    let hes : Array[Int] = []
    let mut cur = f.half_edge
    for _k = 0; _k < f.degree; _k = _k + 1 {
      hes.push(cur)
      cur = mesh.half_edges[cur].next
    }
    for k = 0; k < f.degree; k = k + 1 {
      let he_cur = mesh.half_edges[hes[k]]
      let he_prev = mesh.half_edges[hes[(k + f.degree - 1) % f.degree]]
      let v_corner = he_cur.origin
      let e_next = edge_base + he_cur.edge
      let e_prev = edge_base + he_prev.edge
      new_faces.push([v_corner, e_next, fv, e_prev])
    }
  }

  HalfEdgeMesh::from_indexed_faces(new_positions, new_faces, new_creases)
}
