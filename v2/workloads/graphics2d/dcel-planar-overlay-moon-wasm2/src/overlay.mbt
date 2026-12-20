// ============================================================================
// Sweep-Line Segment Splitter, Overlay Builder & Dual-Graph Label Propagation
// ============================================================================

fn collect_face_cycles(dcel : Dcel, fid : Int) -> Array[Int] {
  let starts : Array[Int] = []
  let f = dcel.faces[fid]
  if f.outer_edge >= 0 {
    starts.push(f.outer_edge)
  }
  for i = 0; i < f.inner_holes.length(); i = i + 1 {
    starts.push(f.inner_holes[i])
  }
  starts
}

fn propagate_overlay_labels(dcel : Dcel) -> Unit {
  let nfaces = dcel.faces.length()
  let visited = Array::make(nfaces, false)
  let q : @deque.Deque[Int] = @deque.from_array([])
  visited[0] = true
  q.push_back(0)

  while !q.is_empty() {
    match q.pop_front() {
      Some(fid) => {
        let f = dcel.faces[fid]
        let starts = collect_face_cycles(dcel, fid)
        for si = 0; si < starts.length(); si = si + 1 {
          let s_edge = starts[si]
          let mut cur = s_edge
          while true {
            let e = dcel.edges[cur]
            let nb_fid = dcel.edges[e.twin].face
            if nb_fid >= 0 && !visited[nb_fid] {
              visited[nb_fid] = true
              let next_a = if e.from_a { !f.inside_a } else { f.inside_a }
              let next_b = if e.from_b { !f.inside_b } else { f.inside_b }
              dcel.faces[nb_fid].inside_a = next_a
              dcel.faces[nb_fid].inside_b = next_b
              q.push_back(nb_fid)
            }
            cur = e.next
            if cur == s_edge {
              break
            }
          }
        }
      }
      None => break
    }
  }
}

fn sort_splits(pts : Array[(Rat, Pt)]) -> Array[Pt] {
  for i = 1; i < pts.length(); i = i + 1 {
    let key = pts[i]
    let mut j = i - 1
    while j >= 0 && pts[j].0.cmp(key.0) > 0 {
      pts[j + 1] = pts[j]
      j = j - 1
    }
    pts[j + 1] = key
  }
  let uniq : Array[Pt] = []
  for i = 0; i < pts.length(); i = i + 1 {
    let p = pts[i].1
    if uniq.length() == 0 || !uniq[uniq.length() - 1].eq(p) {
      uniq.push(p)
    }
  }
  uniq
}

fn build_planar_overlay(segs : Array[SegInput]) -> Dcel raise DcelError {
  let n = segs.length()
  let splits : Array[Array[(Rat, Pt)]] = Array::makei(n, fn(i) {
    [(Rat::zero(), segs[i].a), (Rat::one(), segs[i].b)]
  })

  // Bounding boxes for sweep/pruning
  let min_xs : Array[Double] = []
  let max_xs : Array[Double] = []
  let min_ys : Array[Double] = []
  let max_ys : Array[Double] = []
  for i = 0; i < n; i = i + 1 {
    let ax = segs[i].a.x.to_double()
    let ay = segs[i].a.y.to_double()
    let bx = segs[i].b.x.to_double()
    let by = segs[i].b.y.to_double()
    min_xs.push(if ax < bx { ax } else { bx })
    max_xs.push(if ax > bx { ax } else { bx })
    min_ys.push(if ay < by { ay } else { by })
    max_ys.push(if ay > by { ay } else { by })
  }

  for i = 0; i < n; i = i + 1 {
    for j = i + 1; j < n; j = j + 1 {
      if max_xs[i] < min_xs[j] - 1.0e-6 ||
        max_xs[j] < min_xs[i] - 1.0e-6 ||
        max_ys[i] < min_ys[j] - 1.0e-6 ||
        max_ys[j] < min_ys[i] - 1.0e-6 {
        continue
      }
      match intersect_segments(segs[i].a, segs[i].b, segs[j].a, segs[j].b) {
        NoHit => ()
        PointHit(t, u, pt) => {
          splits[i].push((t, pt))
          splits[j].push((u, pt))
        }
        OverlapHit(s1, s2) => {
          for k = 0; k < s1.length(); k = k + 1 {
            splits[i].push(s1[k])
          }
          for k = 0; k < s2.length(); k = k + 1 {
            splits[j].push(s2[k])
          }
        }
      }
    }
  }

  let dcel = Dcel::new()
  for i = 0; i < n; i = i + 1 {
    let chain = sort_splits(splits[i])
    for k = 0; k + 1 < chain.length(); k = k + 1 {
      let u = dcel.intern_vertex(chain[k])
      let v = dcel.intern_vertex(chain[k + 1])
      if u != v {
        dcel.add_edge_pair(u, v, segs[i].from_a, segs[i].from_b)
      }
    }
  }

  dcel.sort_incident_and_link()
  dcel.extract_faces_and_holes()
  propagate_overlay_labels(dcel)
  dcel
}
