// Modified Zorin-Schroder Butterfly Interpolating Subdivision (1996)

fn opp_vertex_pos(e : BHalfEdge) -> Vec3 {
  e.next.unwrap().next.unwrap().vert.pos
}

fn extraordinary_stencil(center_edge : BHalfEdge) -> Vec3 {
  let v0 = center_edge.vert
  let k = v0.valence()
  let ring : Array[Vec3] = Array(capacity=k)
  let mut cur = center_edge
  for _j = 0; _j < k; _j = _j + 1 {
    ring.push(cur.next.unwrap().vert.pos)
    // Advance CCW around v0: cur.twin.next (or if boundary, cur.prev.twin)
    let prv = cur.prev.unwrap()
    match prv.twin {
      Some(tw) => cur = tw
      None => break
    }
  }

  if ring.length() < k {
    // Boundary-adjacent extraordinary fallback: midpoint + slight tension
    return v0.pos.add(center_edge.next.unwrap().vert.pos).scale(0.5)
  }

  let mut acc = v0.pos.scale(0.75)
  if k == 3 {
    acc = acc
      .add(ring[0].scale(5.0 / 12.0))
      .add(ring[1].scale(-1.0 / 12.0))
      .add(ring[2].scale(-1.0 / 12.0))
  } else if k == 4 {
    acc = acc
      .add(ring[0].scale(3.0 / 8.0))
      .add(ring[2].scale(-1.0 / 8.0))
  } else {
    let kf = k.to_double()
    let two_pi = 2.0 * @math.PI
    for j = 0; j < k; j = j + 1 {
      let theta = two_pi * j.to_double() / kf
      let sj = (0.25 + @math.cos(theta) + 0.5 * @math.cos(2.0 * theta)) / kf
      acc = acc.add(ring[j].scale(sj))
    }
  }
  acc
}

fn regular_butterfly_stencil(e : BHalfEdge, tw : BHalfEdge) -> Vec3 {
  let p0 = e.vert.pos
  let p1 = tw.vert.pos
  let a0 = opp_vertex_pos(e)
  let a1 = opp_vertex_pos(tw)

  let b0 = match e.prev.unwrap().twin {
    Some(w) => opp_vertex_pos(w)
    None => p0.add(a0).sub(p1)
  }
  let b1 = match e.next.unwrap().twin {
    Some(w) => opp_vertex_pos(w)
    None => p1.add(a0).sub(p0)
  }
  let b2 = match tw.prev.unwrap().twin {
    Some(w) => opp_vertex_pos(w)
    None => p1.add(a1).sub(p0)
  }
  let b3 = match tw.next.unwrap().twin {
    Some(w) => opp_vertex_pos(w)
    None => p0.add(a1).sub(p1)
  }

  p0
  .add(p1)
  .scale(0.5)
  .add(a0.add(a1).scale(0.125))
  .add(b0.add(b1).add(b2).add(b3).scale(-0.0625))
}

fn boundary_butterfly_stencil(e : BHalfEdge) -> Vec3 {
  // 4-point cubic interpolating boundary stencil: (-1/16, 9/16, 9/16, -1/16)
  let p0 = e.vert.pos
  let p1 = e.next.unwrap().vert.pos

  // Find previous boundary vertex before p0: walk fan around p0 clockwise until twin is None
  let mut prev_b_pos = p0.scale(2.0).sub(p1)
  let mut cur = e
  for _step = 0; _step < 32; _step = _step + 1 {
    let nxt_cw = cur.next.unwrap()
    match nxt_cw.twin {
      Some(tw) => cur = tw
      None => {
        // cur.prev is not boundary; wait: cur goes from p0? Let's walk outgoing edges around p0 via twin.next
        break
      }
    }
  }
  // Walk CCW from e via e.prev.twin until hitting incoming boundary edge whose origin is prev_b
  cur = e
  for _step = 0; _step < 32; _step = _step + 1 {
    let prv = cur.prev.unwrap()
    match prv.twin {
      Some(tw) => cur = tw
      None => {
        prev_b_pos = prv.vert.pos
        break
      }
    }
  }

  // Walk around p1 from e.next via twin.prev until hitting outgoing boundary edge whose dest is next_b
  let mut next_b_pos = p1.scale(2.0).sub(p0)
  let mut cur2 = e.next.unwrap()
  for _step = 0; _step < 32; _step = _step + 1 {
    match cur2.twin {
      Some(tw) => cur2 = tw.next.unwrap()
      None => {
        next_b_pos = cur2.next.unwrap().vert.pos
        break
      }
    }
  }

  p0
  .add(p1)
  .scale(9.0 / 16.0)
  .add(prev_b_pos.add(next_b_pos).scale(-1.0 / 16.0))
}

fn compute_edge_midpoint(e : BHalfEdge) -> Vec3 {
  match e.twin {
    None => boundary_butterfly_stencil(e)
    Some(tw) => {
      let v0 = e.vert
      let v1 = tw.vert
      let reg0 = !v0.is_boundary && v0.valence() == 6
      let reg1 = !v1.is_boundary && v1.valence() == 6
      if reg0 && reg1 {
        regular_butterfly_stencil(e, tw)
      } else if !reg0 && reg1 {
        extraordinary_stencil(e)
      } else if reg0 && !reg1 {
        extraordinary_stencil(tw)
      } else {
        extraordinary_stencil(e).add(extraordinary_stencil(tw)).scale(0.5)
      }
    }
  }
}

pub fn subdivide_butterfly(mesh : ButterflyMesh) -> ButterflyMesh {
  let new_positions : Array[Vec3] = Array(
    capacity=mesh.verts.length() + mesh.edges.length(),
  )
  // Interpolating property: copy all existing vertices verbatim
  for i = 0; i < mesh.verts.length(); i = i + 1 {
    new_positions.push(mesh.verts[i].pos)
  }

  // Assign an edge midpoint index to every half-edge (shared with twin)
  let edge_mid_idx : Array[Int] = Array::make(mesh.edges.length(), -1)
  for i = 0; i < mesh.edges.length(); i = i + 1 {
    if edge_mid_idx[i] >= 0 {
      continue
    }
    let e = mesh.edges[i]
    let mid_pos = compute_edge_midpoint(e)
    let idx = new_positions.length()
    new_positions.push(mid_pos)
    edge_mid_idx[i] = idx
    match e.twin {
      Some(tw) => edge_mid_idx[tw.id] = idx
      None => ()
    }
  }

  let new_tris : Array[(Int, Int, Int)] = Array(
    capacity=mesh.faces.length() * 4,
  )
  for fi = 0; fi < mesh.faces.length(); fi = fi + 1 {
    let e0 = mesh.faces[fi].edge.unwrap()
    let e1 = e0.next.unwrap()
    let e2 = e1.next.unwrap()

    let v0 = e0.vert.id
    let v1 = e1.vert.id
    let v2 = e2.vert.id

    let m01 = edge_mid_idx[e0.id]
    let m12 = edge_mid_idx[e1.id]
    let m20 = edge_mid_idx[e2.id]

    new_tris.push((v0, m01, m20))
    new_tris.push((v1, m12, m01))
    new_tris.push((v2, m20, m12))
    new_tris.push((m01, m12, m20))
  }

  ButterflyMesh::from_indexed(new_positions, new_tris)
}
