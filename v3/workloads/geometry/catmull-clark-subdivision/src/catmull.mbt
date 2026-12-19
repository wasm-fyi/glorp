// DeRose-Kass-Truong (1998) Semi-Sharp Catmull-Clark Subdivision

fn clamp01(x : Double) -> Double {
  if x < 0.0 {
    0.0
  } else if x > 1.0 {
    1.0
  } else {
    x
  }
}

fn lerp_vec3(a : Vec3, b : Vec3, t : Double) -> Vec3 {
  a.scale(1.0 - t).add(b.scale(t))
}

fn collect_vertex_fan(
  start : CCHalfEdge,
  cur : CCHalfEdge,
  depth : Int,
  out : Array[CCHalfEdge],
) -> Unit {
  if depth > 64 {
    return
  }
  out.push(cur)
  match cur.prev.unwrap().twin {
    Some(tw) =>
      if tw.id != start.id {
        collect_vertex_fan(start, tw, depth + 1, out)
      }
    None => ()
  }
}

pub fn subdivide_catmull_clark(mesh : CCMesh) -> CCMesh {
  let num_v = mesh.verts.length()
  let num_f = mesh.faces.length()

  // 1. Compute Face Points (centroid of each ngon face)
  let face_pts : Array[Vec3] = Array(capacity=num_f)
  for fi = 0; fi < num_f; fi = fi + 1 {
    let f = mesh.faces[fi]
    let mut sum = Vec3::new(0.0, 0.0, 0.0)
    let mut cur = f.edge.unwrap()
    for _k = 0; _k < f.degree; _k = _k + 1 {
      sum = sum.add(cur.vert.pos)
      cur = cur.next.unwrap()
    }
    face_pts.push(sum.scale(1.0 / f.degree.to_double()))
  }

  // 2. Compute Edge Points & assign edge-vertex indices
  let new_positions : Array[Vec3] = Array(
    capacity=num_v + num_f + mesh.edges.length() / 2 + 16,
  )
  // Reserve slots 0..num_v-1 for updated control vertices, num_v..num_v+num_f-1 for face points
  for i = 0; i < num_v; i = i + 1 {
    new_positions.push(mesh.verts[i].pos)
  }
  for fi = 0; fi < num_f; fi = fi + 1 {
    new_positions.push(face_pts[fi])
  }

  let edge_vid : Array[Int] = Array::make(mesh.edges.length(), -1)
  let edge_midpoints : Array[Vec3] = Array::make(
    mesh.edges.length(),
    Vec3::new(0.0, 0.0, 0.0),
  )

  for i = 0; i < mesh.edges.length(); i = i + 1 {
    let e = mesh.edges[i]
    let p0 = e.vert.pos
    let p1 = e.next.unwrap().vert.pos
    let mid = p0.add(p1).scale(0.5)
    edge_midpoints[i] = mid
    if edge_vid[i] >= 0 {
      continue
    }
    let e_pos = match e.twin {
      None => mid
      Some(tw) => {
        let f0 = face_pts[e.face.id]
        let f1 = face_pts[tw.face.id]
        let smooth = p0.add(p1).add(f0).add(f1).scale(0.25)
        let s = e.sharpness
        if s <= 0.0 {
          smooth
        } else if s >= 1.0 {
          mid
        } else {
          lerp_vec3(smooth, mid, s)
        }
      }
    }
    let vid = new_positions.length()
    new_positions.push(e_pos)
    edge_vid[i] = vid
    match e.twin {
      Some(tw) => edge_vid[tw.id] = vid
      None => ()
    }
  }

  // 3. Compute Vertex Points using DeRose-Kass-Truong semi-sharp vertex rules
  let fan : Array[CCHalfEdge] = Array(capacity=16)
  for vi = 0; vi < num_v; vi = vi + 1 {
    let v = mesh.verts[vi]
    fan.clear()
    match v.edge {
      Some(start) => collect_vertex_fan(start, start, 0, fan)
      None => ()
    }
    let n = fan.length()
    if n == 0 {
      continue
    }

    let mut f_sum = Vec3::new(0.0, 0.0, 0.0)
    let mut r_sum = Vec3::new(0.0, 0.0, 0.0)
    let mut sharp_count = 0
    let mut sharp_sum = 0.0
    let sharp_neighbors : Array[Vec3] = Array(capacity=4)

    for k = 0; k < n; k = k + 1 {
      let he = fan[k]
      f_sum = f_sum.add(face_pts[he.face.id])
      r_sum = r_sum.add(edge_midpoints[he.id])
      let eff_s = match he.twin {
        None => 100.0
        Some(_) => he.sharpness
      }
      if eff_s > 0.0 {
        sharp_count += 1
        sharp_sum += clamp01(eff_s)
        sharp_neighbors.push(he.next.unwrap().vert.pos)
      }
    }
    // If boundary vertex, also account for the incoming boundary half-edge
    if v.is_boundary {
      let last_he = fan[n - 1]
      let inc_b = last_he.prev.unwrap()
      if inc_b.twin is None {
        sharp_count += 1
        sharp_sum += 1.0
        sharp_neighbors.push(inc_b.vert.pos)
      }
    }

    let nf = n.to_double()
    let f_avg = f_sum.scale(1.0 / nf)
    let r_avg = r_sum.scale(1.0 / nf)
    let smooth_v = f_avg
      .add(r_avg.scale(2.0))
      .add(v.pos.scale(nf - 3.0))
      .scale(1.0 / nf)

    let updated = if sharp_count <= 1 || n < 3 {
      smooth_v
    } else if sharp_count == 2 {
      let crease_v = v.pos
        .scale(0.75)
        .add(sharp_neighbors[0].add(sharp_neighbors[1]).scale(0.125))
      let s_bar = sharp_sum / 2.0
      lerp_vec3(smooth_v, crease_v, clamp01(s_bar))
    } else {
      // Corner rule (3+ sharp edges): blend towards corner anchor if fractional
      let s_bar = sharp_sum / sharp_count.to_double()
      if s_bar >= 1.0 {
        v.pos
      } else {
        lerp_vec3(smooth_v, v.pos, clamp01(s_bar))
      }
    }
    new_positions[vi] = updated
  }

  // 4. Emit subdivided quad topology and propagate decayed crease sharpness
  let new_polys : Array[Array[Int]] = Array(capacity=mesh.edges.length())
  let new_creases : @hashmap.HashMap[UInt64, Double] = @hashmap.HashMap(
    [],
    capacity=mesh.edges.length() / 2,
  )

  for fi = 0; fi < num_f; fi = fi + 1 {
    let f = mesh.faces[fi]
    let f_vid = num_v + fi
    let mut cur = f.edge.unwrap()
    for _k = 0; _k < f.degree; _k = _k + 1 {
      let prv = cur.prev.unwrap()
      let v_id = cur.vert.id
      let e_next_vid = edge_vid[cur.id]
      let e_prev_vid = edge_vid[prv.id]
      new_polys.push([v_id, e_next_vid, f_vid, e_prev_vid])

      let s_cur = cur.sharpness - 1.0
      if s_cur > 0.0 {
        new_creases.set(undirected_edge_key(v_id, e_next_vid), s_cur)
      }
      let s_prv = prv.sharpness - 1.0
      if s_prv > 0.0 {
        new_creases.set(undirected_edge_key(e_prev_vid, v_id), s_prv)
      }
      cur = cur.next.unwrap()
    }
  }

  CCMesh::from_polygons(new_positions, new_polys, new_creases)
}
