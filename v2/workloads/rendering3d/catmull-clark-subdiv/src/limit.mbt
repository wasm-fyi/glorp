// Exact Catmull-Clark limit surface position & tangent/normal evaluator (Halstead / Stam stencils)
// plus signed volume & surface area metrics.

priv struct LimitSummary {
  limit_positions : Array[Vec3]
  limit_normals : Array[Vec3]
  surface_area : Double
  signed_volume : Double
  avg_valence : Double
}

fn evaluate_limit_surface(mesh : HalfEdgeMesh) -> LimitSummary {
  let nv = mesh.verts.length()
  let limit_positions : Array[Vec3] = Array::make(nv, Vec3::zero())
  let limit_normals : Array[Vec3] = Array::make(nv, Vec3::new(0.0, 1.0, 0.0))
  let mut valence_sum = 0

  for v_idx = 0; v_idx < nv; v_idx = v_idx + 1 {
    let p = mesh.verts[v_idx].pos
    let (star, is_bnd) = mesh.vertex_star(v_idx)
    let n = star.length()
    valence_sum = valence_sum + n
    if n == 0 {
      limit_positions[v_idx] = p
      continue
    }

    if is_bnd {
      let first_he = star[0]
      let last_he = star[n - 1]
      let prev_v = mesh.half_edges[mesh.half_edges[first_he].prev].origin
      let next_v = mesh.half_edges[last_he].dest
      let p_prev = mesh.verts[prev_v].pos
      let p_next = mesh.verts[next_v].pos
      // Uniform cubic B-spline limit for boundary/crease curves: (P_-1 + 4 P_0 + P_+1) / 6
      limit_positions[v_idx] = p_prev.add(p.scale(4.0)).add(p_next).scale(1.0 / 6.0)
      let t_bnd = p_next.sub(p_prev)
      let he0 = mesh.half_edges[first_he]
      let p_in = mesh.verts[mesh.half_edges[mesh.half_edges[he0.next].next].origin].pos
      let t_in = p_in.sub(p)
      limit_normals[v_idx] = t_bnd.cross(t_in).normalize()
      continue
    }

    // Check for sharp crease vertices
    let mut sharp_cnt = 0
    let mut sharp_n0 = Vec3::zero()
    let mut sharp_n1 = Vec3::zero()
    for k = 0; k < n; k = k + 1 {
      let he = mesh.half_edges[star[k]]
      if mesh.edges[he.edge].sharpness >= 1.0 {
        if sharp_cnt == 0 {
          sharp_n0 = mesh.verts[he.dest].pos
        } else if sharp_cnt == 1 {
          sharp_n1 = mesh.verts[he.dest].pos
        }
        sharp_cnt = sharp_cnt + 1
      }
    }

    if sharp_cnt >= 3 {
      limit_positions[v_idx] = p
      let he0 = mesh.half_edges[star[0]]
      let he1 = mesh.half_edges[star[1]]
      let d0 = mesh.verts[he0.dest].pos.sub(p)
      let d1 = mesh.verts[he1.dest].pos.sub(p)
      limit_normals[v_idx] = d0.cross(d1).normalize()
      continue
    } else if sharp_cnt == 2 {
      limit_positions[v_idx] = sharp_n0.add(p.scale(4.0)).add(sharp_n1).scale(1.0 / 6.0)
    } else {
      // Smooth Catmull-Clark Halstead limit stencil:
      // P_inf = (n^2 * P + sum_i (4 * E_i + F_i)) / (n * (n + 5))
      let n_d = n.to_double()
      let mut sum_ef = Vec3::zero()
      for k = 0; k < n; k = k + 1 {
        let he = mesh.half_edges[star[k]]
        let p_edge = mesh.verts[he.dest].pos
        // Opposite corner of the quad
        let p_opp = mesh.verts[mesh.half_edges[he.next].dest].pos
        sum_ef = sum_ef.add(p_edge.scale(4.0)).add(p_opp)
      }
      let denom = n_d * (n_d + 5.0)
      limit_positions[v_idx] = p.scale(n_d * n_d).add(sum_ef).scale(1.0 / denom)
    }

    // Halstead/Biermann limit tangents u_1, u_2
    let n_d = n.to_double()
    let c_n = cos_d(PI / n_d)
    let inner = 4.0 + c_n * c_n
    let sigma = 1.0 / (4.0 + inner.sqrt())
    let mut t1 = Vec3::zero()
    let mut t2 = Vec3::zero()
    for k = 0; k < n; k = k + 1 {
      let he = mesh.half_edges[star[k]]
      let p_edge = mesh.verts[he.dest].pos
      let p_opp = mesh.verts[mesh.half_edges[he.next].dest].pos
      let ang = TWO_PI * k.to_double() / n_d
      let ang_f = TWO_PI * (k.to_double() + 0.5) / n_d
      let w_e1 = (1.0 + sigma * c_n) * cos_d(ang)
      let w_e2 = (1.0 + sigma * c_n) * sin_d(ang)
      let w_f1 = sigma * cos_d(ang_f)
      let w_f2 = sigma * sin_d(ang_f)
      t1 = t1.add(p_edge.scale(w_e1)).add(p_opp.scale(w_f1))
      t2 = t2.add(p_edge.scale(w_e2)).add(p_opp.scale(w_f2))
    }
    limit_normals[v_idx] = t1.cross(t2).normalize()
  }

  // Compute quad surface area & signed volume using limit vertex positions
  let mut area = 0.0
  let mut vol6 = 0.0
  for f_idx = 0; f_idx < mesh.faces.length(); f_idx = f_idx + 1 {
    let f = mesh.faces[f_idx]
    let he0 = mesh.half_edges[f.half_edge]
    let he1 = mesh.half_edges[he0.next]
    let he2 = mesh.half_edges[he1.next]
    let v0 = limit_positions[he0.origin]
    let v1 = limit_positions[he1.origin]
    let v2 = limit_positions[he2.origin]
    let v3 = limit_positions[he2.dest]

    let c1 = v1.sub(v0).cross(v2.sub(v0))
    let c2 = v2.sub(v0).cross(v3.sub(v0))
    area = area + 0.5 * (c1.len() + c2.len())
    vol6 = vol6 + v0.dot(v1.cross(v2)) + v0.dot(v2.cross(v3))
  }

  {
    limit_positions,
    limit_normals,
    surface_area: area,
    signed_volume: vol6 / 6.0,
    avg_valence: valence_sum.to_double() / nv.to_double(),
  }
}
