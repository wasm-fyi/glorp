pub struct RuppertStats {
  mut vertices : Int
  mut interior_faces : Int
  mut subsegments : Int
  mut seg_splits : Int
  mut circum_inserts : Int
  mut encroached_aborts : Int
  mut min_sin2 : Double
  mut max_b_ratio2 : Double
}

fn find_seg_edge(mesh : Mesh, seg : Segment) -> HalfEdge? {
  match seg.edge_ab {
    Some(e) => {
      if he_face(e).alive && e.constrained && e.seg_id == seg.id {
        let u = e.origin
        let v = he_next(e).origin
        if (u.id == seg.a.id && v.id == seg.b.id) ||
          (u.id == seg.b.id && v.id == seg.a.id) {
          return Some(e)
        }
      }
    }
    None => ()
  }
  for i = 0; i < mesh.edges.length(); i = i + 1 {
    let e = mesh.edges[i]
    if !he_face(e).alive || !e.constrained || e.seg_id != seg.id {
      continue
    }
    let u = e.origin
    let v = he_next(e).origin
    if (u.id == seg.a.id && v.id == seg.b.id) ||
      (u.id == seg.b.id && v.id == seg.a.id) {
      seg.edge_ab = Some(e)
      return Some(e)
    }
  }
  None
}

fn is_seg_encroached_locally(mesh : Mesh, seg : Segment) -> Bool {
  match find_seg_edge(mesh, seg) {
    Some(e) => {
      let f_l = he_face(e)
      if f_l.alive {
        let opp1 = he_prev(e).origin
        if !opp1.is_super &&
          encroaches_diametral(
            seg.a.x,
            seg.a.y,
            seg.b.x,
            seg.b.y,
            opp1.x,
            opp1.y,
          ) {
          return true
        }
      }
      match e.twin {
        Some(et) => {
          let f_r = he_face(et)
          if f_r.alive {
            let opp2 = he_prev(et).origin
            if !opp2.is_super &&
              encroaches_diametral(
                seg.a.x,
                seg.a.y,
                seg.b.x,
                seg.b.y,
                opp2.x,
                opp2.y,
              ) {
              return true
            }
          }
        }
        None => ()
      }
      false
    }
    None => false
  }
}

fn mark_sharp_vertices(mesh : Mesh) -> Unit {
  let adj : @hashmap.HashMap[Int, Array[(Double, Double)]] = @hashmap.from_array([],
  )
  for i = 0; i < mesh.segments.length(); i = i + 1 {
    let s = mesh.segments[i]
    let dx = s.b.x - s.a.x
    let dy = s.b.y - s.a.y
    let len = (dx * dx + dy * dy).sqrt()
    if len < 1.0e-12 {
      continue
    }
    let ux = dx / len
    let uy = dy / len
    match adj.get(s.a.id) {
      Some(arr) => arr.push((ux, uy))
      None => adj.set(s.a.id, [(ux, uy)])
    }
    match adj.get(s.b.id) {
      Some(arr) => arr.push((-ux, -uy))
      None => adj.set(s.b.id, [(-ux, -uy)])
    }
  }
  for i = 0; i < mesh.verts.length(); i = i + 1 {
    let v = mesh.verts[i]
    match adj.get(v.id) {
      Some(dirs) =>
        for j = 0; j < dirs.length(); j = j + 1 {
          for k = j + 1; k < dirs.length(); k = k + 1 {
            let dot = dirs[j].0 * dirs[k].0 + dirs[j].1 * dirs[k].1
            // Angle < ~60 deg => cos(60) = 0.5
            if dot > 0.49 {
              v.sharp = true
            }
          }
        }
      None => ()
    }
  }
}

fn compute_split_point(seg : Segment) -> (Double, Double) {
  let ax = seg.a.x
  let ay = seg.a.y
  let bx = seg.b.x
  let by = seg.b.y
  let len = dist2(ax, ay, bx, by).sqrt()
  if seg.a.sharp && !seg.b.sharp && len > 1.0e-4 {
    // Concentric shell power-of-two radius from sharp endpoint a
    let mut r = 1.0
    while r * 2.0 < len * 0.75 {
      r = r * 2.0
    }
    while r > len * 0.65 && r > 1.0e-4 {
      r = r * 0.5
    }
    let t = r / len
    if t > 0.15 && t < 0.85 {
      return (ax + t * (bx - ax), ay + t * (by - ay))
    }
  } else if seg.b.sharp && !seg.a.sharp && len > 1.0e-4 {
    let mut r = 1.0
    while r * 2.0 < len * 0.75 {
      r = r * 2.0
    }
    while r > len * 0.65 && r > 1.0e-4 {
      r = r * 0.5
    }
    let t = 1.0 - r / len
    if t > 0.15 && t < 0.85 {
      return (ax + t * (bx - ax), ay + t * (by - ay))
    }
  }
  (0.5 * (ax + bx), 0.5 * (ay + by))
}

fn face_needs_refine(f : Face, target_b2 : Double, max_area : Double) -> Double {
  let rb = f.b_ratio2 / target_b2
  let ra = if max_area > 0.0 { f.area / max_area } else { 0.0 }
  if rb > 1.0 && rb >= ra {
    rb + 10.0
  } else if ra > 1.0 {
    ra
  } else {
    0.0
  }
}

fn enqueue_touched(
  mesh : Mesh,
  touched_faces : Array[Face],
  new_segs : Array[Segment],
  enc_q : @deque.Deque[Segment],
  in_enc_q : @hashmap.HashMap[Int, Int],
  skinny_pq : @priority_queue.PriorityQueue[SkinnyCand],
  target_b2 : Double,
  max_area : Double,
  min_seg_len2 : Double,
) -> Unit {
  for i = 0; i < new_segs.length(); i = i + 1 {
    let s = new_segs[i]
    if s.active &&
      dist2(s.a.x, s.a.y, s.b.x, s.b.y) > min_seg_len2 &&
      is_seg_encroached_locally(mesh, s) {
      match in_enc_q.get(s.id) {
        Some(g) =>
          if g != s.split_gen {
            in_enc_q.set(s.id, s.split_gen)
            enc_q.push_back(s)
          }
        None => {
          in_enc_q.set(s.id, s.split_gen)
          enc_q.push_back(s)
        }
      }
    }
  }
  for i = 0; i < touched_faces.length(); i = i + 1 {
    let f = touched_faces[i]
    if !f.alive {
      continue
    }
    if !f.is_exterior {
      let score = face_needs_refine(f, target_b2, max_area)
      if score > 0.0 {
        skinny_pq.push({ b_ratio2: score, face: f, gen: f.gen })
      }
    }
    let e0 = face_edge(f)
    let es = [e0, he_next(e0), he_next(he_next(e0))]
    for j = 0; j < 3; j = j + 1 {
      let e = es[j]
      if e.constrained && e.seg_id >= 0 && e.seg_id < mesh.segments.length() {
        let s = mesh.segments[e.seg_id]
        if s.active &&
          dist2(s.a.x, s.a.y, s.b.x, s.b.y) > min_seg_len2 &&
          is_seg_encroached_locally(mesh, s) {
          match in_enc_q.get(s.id) {
            Some(g) =>
              if g != s.split_gen {
                in_enc_q.set(s.id, s.split_gen)
                enc_q.push_back(s)
              }
            None => {
              in_enc_q.set(s.id, s.split_gen)
              enc_q.push_back(s)
            }
          }
        }
      }
    }
  }
}

pub fn run_ruppert(
  mesh : Mesh,
  target_b : Double,
  max_area : Double,
  max_steiner : Int,
) -> RuppertStats {
  mark_sharp_vertices(mesh)
  let target_b2 = target_b * target_b
  let min_seg_len2 = 1.0e-4

  let enc_q : @deque.Deque[Segment] = @deque.from_array([])
  let in_enc_q : @hashmap.HashMap[Int, Int] = @hashmap.from_array([])
  let skinny_pq : @priority_queue.PriorityQueue[SkinnyCand] = @priority_queue.from_array([],
  )

  for i = 0; i < mesh.segments.length(); i = i + 1 {
    let s = mesh.segments[i]
    if s.active &&
      dist2(s.a.x, s.a.y, s.b.x, s.b.y) > min_seg_len2 &&
      is_seg_encroached_locally(mesh, s) {
      in_enc_q.set(s.id, s.split_gen)
      enc_q.push_back(s)
    }
  }

  for i = 0; i < mesh.faces.length(); i = i + 1 {
    let f = mesh.faces[i]
    if f.alive && !f.is_exterior {
      let score = face_needs_refine(f, target_b2, max_area)
      if score > 0.0 {
        skinny_pq.push({ b_ratio2: score, face: f, gen: f.gen })
      }
    }
  }

  let stats : RuppertStats = {
    vertices: 0,
    interior_faces: 0,
    subsegments: 0,
    seg_splits: 0,
    circum_inserts: 0,
    encroached_aborts: 0,
    min_sin2: 1.0,
    max_b_ratio2: 0.0,
  }

  let mut steiner = 0
  while steiner < max_steiner {
    if !enc_q.is_empty() {
      let s = match enc_q.pop_front() {
        Some(x) => x
        None => break
      }
      if !s.active || dist2(s.a.x, s.a.y, s.b.x, s.b.y) <= min_seg_len2 {
        continue
      }
      match find_seg_edge(mesh, s) {
        Some(e) => {
          let (mx, my) = compute_split_point(s)
          let mv = mesh.new_vertex(mx, my)
          let touched : Array[Face] = []
          let new_segs : Array[Segment] = []
          mesh.split_edge_2to4(e, mv, touched, new_segs)
          s.split_gen += 1
          stats.seg_splits += 1
          steiner += 1
          enqueue_touched(
            mesh,
            touched,
            new_segs,
            enc_q,
            in_enc_q,
            skinny_pq,
            target_b2,
            max_area,
            min_seg_len2,
          )
        }
        None => ()
      }
      continue
    }

    let cand = match skinny_pq.pop() {
      Some(c) => c
      None => break
    }
    let f = cand.face
    if !f.alive ||
      f.is_exterior ||
      f.gen != cand.gen ||
      face_needs_refine(f, target_b2, max_area) <= 0.0 {
      continue
    }

    let cx = f.cx
    let cy = f.cy
    let encroached_segs : Array[Segment] = []
    for i = 0; i < mesh.segments.length(); i = i + 1 {
      let s = mesh.segments[i]
      if !s.active || dist2(s.a.x, s.a.y, s.b.x, s.b.y) <= min_seg_len2 {
        continue
      }
      if encroaches_diametral(s.a.x, s.a.y, s.b.x, s.b.y, cx, cy) {
        encroached_segs.push(s)
      }
    }

    if encroached_segs.length() > 0 {
      stats.encroached_aborts += 1
      for i = 0; i < encroached_segs.length(); i = i + 1 {
        let s = encroached_segs[i]
        match in_enc_q.get(s.id) {
          Some(g) =>
            if g != s.split_gen {
              in_enc_q.set(s.id, s.split_gen)
              enc_q.push_back(s)
            }
          None => {
            in_enc_q.set(s.id, s.split_gen)
            enc_q.push_back(s)
          }
        }
      }
      // Keep candidate alive in priority queue so it gets revisited after segment splits
      skinny_pq.push(cand)
      continue
    }

    let (loc_f, _) = mesh.find_face_for_point(cx, cy)
    if !loc_f.alive || loc_f.is_exterior {
      continue
    }
    let touched : Array[Face] = []
    let new_segs : Array[Segment] = []
    let _ = mesh.insert_point(cx, cy, touched, new_segs)
    stats.circum_inserts += 1
    steiner += 1
    enqueue_touched(
      mesh,
      touched,
      new_segs,
      enc_q,
      in_enc_q,
      skinny_pq,
      target_b2,
      max_area,
      min_seg_len2,
    )
  }

  for i = 0; i < mesh.verts.length(); i = i + 1 {
    if !mesh.verts[i].is_super {
      stats.vertices += 1
    }
  }
  for i = 0; i < mesh.segments.length(); i = i + 1 {
    if mesh.segments[i].active {
      stats.subsegments += 1
    }
  }
  for i = 0; i < mesh.faces.length(); i = i + 1 {
    let f = mesh.faces[i]
    if f.alive && !f.is_exterior {
      stats.interior_faces += 1
      let (v0, v1, v2) = face_verts(f)
      let ms2 = min_angle_sin2(v0.x, v0.y, v1.x, v1.y, v2.x, v2.y)
      if ms2 < stats.min_sin2 {
        stats.min_sin2 = ms2
      }
      if f.b_ratio2 > stats.max_b_ratio2 {
        stats.max_b_ratio2 = f.b_ratio2
      }
    }
  }
  stats
}
