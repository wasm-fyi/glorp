// ============================================================================
// WasmGC Doubly-Connected Edge List (DCEL): Vertices, HalfEdges, Faces & Holes
// ============================================================================

priv suberror DcelError {
  DegenerateSegment(Int)
  BrokenHalfEdgeCycle(Int)
}

priv struct Vertex {
  pt : Pt
  incident : Array[Int] // outgoing half-edge IDs
}

priv struct HalfEdge {
  origin : Int
  twin : Int
  mut next : Int
  mut face : Int
  from_a : Bool
  from_b : Bool
  mut visited : Bool
}

priv struct Face {
  outer_edge : Int       // -1 for unbounded face
  inner_holes : Array[Int]
  area2 : Rat            // > 0 for outer CCW, < 0 for hole CW
  is_unbounded : Bool
  mut parent_face : Int
  mut depth : Int
  mut inside_a : Bool
  mut inside_b : Bool
  min_x : Double
  min_y : Double
  max_x : Double
  max_y : Double
}

priv struct Dcel {
  vertices : Array[Vertex]
  edges : Array[HalfEdge]
  faces : Array[Face]
  pt_map : @hashmap.HashMap[UInt64, Array[Int]]
  edge_dedup : @hashmap.HashMap[UInt64, Int]
}

fn Dcel::new() -> Dcel {
  {
    vertices: [],
    edges: [],
    faces: [],
    pt_map: @hashmap.from_array([]),
    edge_dedup: @hashmap.from_array([]),
  }
}

fn Dcel::intern_vertex(self : Dcel, pt : Pt) -> Int {
  let k = pt.key_hash()
  match self.pt_map.get(k) {
    Some(bucket) => {
      for i = 0; i < bucket.length(); i = i + 1 {
        let vid = bucket[i]
        if self.vertices[vid].pt.eq(pt) {
          return vid
        }
      }
      let vid = self.vertices.length()
      self.vertices.push({ pt, incident: [] })
      bucket.push(vid)
      vid
    }
    None => {
      let vid = self.vertices.length()
      self.vertices.push({ pt, incident: [] })
      self.pt_map.set(k, [vid])
      vid
    }
  }
}

fn Dcel::add_edge_pair(
  self : Dcel,
  u : Int,
  v : Int,
  from_a : Bool,
  from_b : Bool,
) -> Unit raise DcelError {
  if u == v {
    raise DegenerateSegment(u)
  }
  let fwd_key = (u.to_uint64() << 32) | v.to_uint64()
  match self.edge_dedup.get(fwd_key) {
    Some(existing_id) => {
      // Merge layer provenance flags on coincident half-edges
      let e = self.edges[existing_id]
      let t = self.edges[e.twin]
      self.edges[existing_id] = {
        ..e,
        from_a: e.from_a || from_a,
        from_b: e.from_b || from_b,
      }
      self.edges[e.twin] = {
        ..t,
        from_a: t.from_a || from_a,
        from_b: t.from_b || from_b,
      }
      return
    }
    None => ()
  }

  let e0_id = self.edges.length()
  let e1_id = e0_id + 1
  self.edges.push({
    origin: u,
    twin: e1_id,
    next: -1,
    face: -1,
    from_a,
    from_b,
    visited: false,
  })
  self.edges.push({
    origin: v,
    twin: e0_id,
    next: -1,
    face: -1,
    from_a,
    from_b,
    visited: false,
  })
  self.vertices[u].incident.push(e0_id)
  self.vertices[v].incident.push(e1_id)
  self.edge_dedup.set(fwd_key, e0_id)
  let rev_key = (v.to_uint64() << 32) | u.to_uint64()
  self.edge_dedup.set(rev_key, e1_id)
}

fn Dcel::sort_incident_and_link(self : Dcel) -> Unit {
  for vid = 0; vid < self.vertices.length(); vid = vid + 1 {
    let v = self.vertices[vid]
    let inc = v.incident
    let n = inc.length()
    if n == 0 {
      continue
    }
    // Insertion sort outgoing half-edges counter-clockwise around vertex v
    for i = 1; i < n; i = i + 1 {
      let key_eid = inc[i]
      let key_dst = self.vertices[self.edges[self.edges[key_eid].twin].origin].pt
      let kdx = key_dst.x.sub(v.pt.x)
      let kdy = key_dst.y.sub(v.pt.y)
      let mut j = i - 1
      while j >= 0 {
        let jeid = inc[j]
        let jdst = self.vertices[self.edges[self.edges[jeid].twin].origin].pt
        let jdx = jdst.x.sub(v.pt.x)
        let jdy = jdst.y.sub(v.pt.y)
        if cmp_angle(jdx, jdy, kdx, kdy) > 0 {
          inc[j + 1] = jeid
          j = j - 1
        } else {
          break
        }
      }
      inc[j + 1] = key_eid
    }
    // Link twin(e_in) -> next = previous outgoing edge in CCW order (left-turn face rule)
    for i = 0; i < n; i = i + 1 {
      let e_out = inc[i]
      let e_in = self.edges[e_out].twin
      let prev_idx = if i == 0 { n - 1 } else { i - 1 }
      let next_out = inc[prev_idx]
      self.edges[e_in].next = next_out
    }
  }
}

fn Dcel::point_in_cycle(self : Dcel, start_edge : Int, test_pt : Pt) -> Bool {
  // Exact ray casting along +X from test_pt
  let mut inside = false
  let mut cur = start_edge
  let mut step_cnt = 0
  while step_cnt <= self.edges.length() {
    let a = self.vertices[self.edges[cur].origin].pt
    let b = self.vertices[self.edges[self.edges[cur].twin].origin].pt
    let ay_gt = a.y.cmp(test_pt.y) > 0
    let by_gt = b.y.cmp(test_pt.y) > 0
    if ay_gt != by_gt {
      let dy = b.y.sub(a.y)
      let t = test_pt.y.sub(a.y).div(dy)
      let x_int = a.x.add(b.x.sub(a.x).mul(t))
      if test_pt.x.cmp(x_int) < 0 {
        inside = !inside
      }
    }
    cur = self.edges[cur].next
    step_cnt = step_cnt + 1
    if cur == start_edge {
      break
    }
  }
  inside
}

fn Dcel::extract_faces_and_holes(self : Dcel) -> Unit raise DcelError {
  // Face 0 is the unbounded outer face
  self.faces.push({
    outer_edge: -1,
    inner_holes: [],
    area2: Rat::zero(),
    is_unbounded: true,
    parent_face: -1,
    depth: 0,
    inside_a: false,
    inside_b: false,
    min_x: -1.0e9,
    min_y: -1.0e9,
    max_x: 1.0e9,
    max_y: 1.0e9,
  })

  let hole_cycles : Array[(Int, Pt)] = [] // (cycle_start_edge, rep_pt)
  let outer_faces : Array[Int] = []

  for eid = 0; eid < self.edges.length(); eid = eid + 1 {
    if self.edges[eid].visited {
      continue
    }
    let mut cur = eid
    let mut area2 = Rat::zero()
    let mut min_x = 1.0e12
    let mut min_y = 1.0e12
    let mut max_x = -1.0e12
    let mut max_y = -1.0e12
    let cycle_edges : Array[Int] = []
    let mut steps = 0

    while true {
      if cur < 0 || steps > self.edges.length() {
        raise BrokenHalfEdgeCycle(eid)
      }
      self.edges[cur].visited = true
      cycle_edges.push(cur)
      let p = self.vertices[self.edges[cur].origin].pt
      let q = self.vertices[self.edges[self.edges[cur].twin].origin].pt
      let px = p.x.to_double()
      let py = p.y.to_double()
      if px < min_x { min_x = px }
      if py < min_y { min_y = py }
      if px > max_x { max_x = px }
      if py > max_y { max_y = py }
      area2 = area2.add(p.x.mul(q.y).sub(q.x.mul(p.y)))
      cur = self.edges[cur].next
      steps = steps + 1
      if cur == eid {
        break
      }
    }

    if area2.sign() > 0 {
      let fid = self.faces.length()
      for k = 0; k < cycle_edges.length(); k = k + 1 {
        self.edges[cycle_edges[k]].face = fid
      }
      self.faces.push({
        outer_edge: eid,
        inner_holes: [],
        area2,
        is_unbounded: false,
        parent_face: 0,
        depth: 1,
        inside_a: false,
        inside_b: false,
        min_x,
        min_y,
        max_x,
        max_y,
      })
      outer_faces.push(fid)
    } else {
      // CW hole cycle: find lexicographically smallest vertex for containment test
      let mut best_pt = self.vertices[self.edges[eid].origin].pt
      for k = 1; k < cycle_edges.length(); k = k + 1 {
        let cand = self.vertices[self.edges[cycle_edges[k]].origin].pt
        if cand.cmp_lex(best_pt) < 0 {
          best_pt = cand
        }
      }
      hole_cycles.push((eid, best_pt))
    }
  }

  // Assign each hole cycle to its tightest enclosing outer face (or face 0)
  for hi = 0; hi < hole_cycles.length(); hi = hi + 1 {
    let (h_edge, rep_pt) = hole_cycles[hi]
    let rx = rep_pt.x.to_double()
    let ry = rep_pt.y.to_double()
    let mut best_fid = 0
    for oi = 0; oi < outer_faces.length(); oi = oi + 1 {
      let fid = outer_faces[oi]
      let f = self.faces[fid]
      if rx >= f.min_x - 1.0e-5 &&
        rx <= f.max_x + 1.0e-5 &&
        ry >= f.min_y - 1.0e-5 &&
        ry <= f.max_y + 1.0e-5 {
        if self.point_in_cycle(f.outer_edge, rep_pt) {
          if best_fid == 0 || f.area2.cmp(self.faces[best_fid].area2) < 0 {
            best_fid = fid
          }
        }
      }
    }
    self.faces[best_fid].inner_holes.push(h_edge)
    let mut cur = h_edge
    while true {
      self.edges[cur].face = best_fid
      cur = self.edges[cur].next
      if cur == h_edge {
        break
      }
    }
  }

  // Build face containment tree depths via outer boundary test
  for i = 0; i < outer_faces.length(); i = i + 1 {
    let fid = outer_faces[i]
    let f = self.faces[fid]
    let rep = self.vertices[self.edges[f.outer_edge].origin].pt
    let rx = rep.x.to_double()
    let ry = rep.y.to_double()
    let mut parent = 0
    for j = 0; j < outer_faces.length(); j = j + 1 {
      if i == j {
        continue
      }
      let cand_id = outer_faces[j]
      let cf = self.faces[cand_id]
      if cf.area2.cmp(f.area2) > 0 &&
        rx >= cf.min_x - 1.0e-5 &&
        rx <= cf.max_x + 1.0e-5 &&
        ry >= cf.min_y - 1.0e-5 &&
        ry <= cf.max_y + 1.0e-5 {
        if self.point_in_cycle(cf.outer_edge, rep) {
          if parent == 0 || cf.area2.cmp(self.faces[parent].area2) < 0 {
            parent = cand_id
          }
        }
      }
    }
    self.faces[fid].parent_face = parent
  }

  // Compute nesting depth for each face
  for i = 0; i < outer_faces.length(); i = i + 1 {
    let fid = outer_faces[i]
    let mut d = 1
    let mut p = self.faces[fid].parent_face
    let mut step_cnt = 0
    while p > 0 && step_cnt < outer_faces.length() {
      d = d + 1
      p = self.faces[p].parent_face
      step_cnt = step_cnt + 1
    }
    self.faces[fid].depth = d
  }
}
