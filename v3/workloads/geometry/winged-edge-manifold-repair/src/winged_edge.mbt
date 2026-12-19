pub struct WEVertex {
  id : Int
  pos : Vec3
  mut edge : WEEdge?
}

pub struct WEFace {
  id : Int
  mut edge : WEEdge?
}

pub struct WEEdge {
  id : Int
  v_start : WEVertex
  v_end : WEVertex
  mut f_left : WEFace?
  mut f_right : WEFace?
  mut pred_left : WEEdge?
  mut succ_left : WEEdge?
  mut pred_right : WEEdge?
  mut succ_right : WEEdge?
}

pub struct WEMesh {
  verts : Array[WEVertex]
  faces : Array[WEFace]
  edges : Array[WEEdge]
  welded_dups : Int
  removed_degen : Int
  split_tjunctions : Int
  flipped_faces : Int
  filled_holes : Int
  filled_tris : Int
}

fn dir_edge_key(u : Int, v : Int) -> Int64 {
  (u.to_int64() << 32) | v.to_int64()
}

fn undir_edge_key(u : Int, v : Int) -> Int64 {
  if u < v {
    (u.to_int64() << 32) | v.to_int64()
  } else {
    (v.to_int64() << 32) | u.to_int64()
  }
}

fn spatial_key(p : Vec3) -> Int64 {
  // Grid cell 1e-3 (well above 1e-7 jitter, well below 1.6 mesh spacing)
  let qx = (p.x * 1000.0).round().to_int64() + 100000L
  let qy = (p.y * 1000.0).round().to_int64() + 100000L
  let qz = (p.z * 1000.0).round().to_int64() + 100000L
  (qx << 42) ^ (qy << 21) ^ qz
}

fn weld_and_clean(
  soup : Array[SoupTri],
) -> (Array[Vec3], Array[(Int, Int, Int)], Int, Int) {
  let verts : Array[Vec3] = []
  let vmap : @hashmap.HashMap[Int64, Int] = @hashmap.from_array([])
  let mut dups = 0
  let mut degen = 0

  let get_vid = fn(p : Vec3) -> Int {
    let k = spatial_key(p)
    match vmap.get(k) {
      Some(id) => {
        dups += 1
        id
      }
      None => {
        let id = verts.length()
        // Snap quantized coordinates cleanly for exact downstream geometry
        let snapped = vec3(
          (p.x * 10000.0).round() / 10000.0,
          (p.y * 10000.0).round() / 10000.0,
          (p.z * 10000.0).round() / 10000.0,
        )
        verts.push(snapped)
        vmap.set(k, id)
        id
      }
    }
  }

  let tris : Array[(Int, Int, Int)] = []
  for i = 0; i < soup.length(); i = i + 1 {
    let t = soup[i]
    let ia = get_vid(t.a)
    let ib = get_vid(t.b)
    let ic = get_vid(t.c)
    if ia == ib || ib == ic || ic == ia {
      degen += 1
      continue
    }
    let ab = verts[ib].sub(verts[ia])
    let ac = verts[ic].sub(verts[ia])
    if ab.cross(ac).len2() < 1.0e-14 {
      degen += 1
      continue
    }
    tris.push((ia, ib, ic))
  }
  (verts, tris, dups, degen)
}

/// Detect and split hanging T-junction vertices lying on triangle edges.
fn resolve_tjunctions(
  verts : Array[Vec3],
  tris : Array[(Int, Int, Int)],
) -> Int {
  let mut splits = 0
  let mut changed = true
  let mut pass = 0
  while changed && pass < 8 {
    changed = false
    pass += 1
    let mut i = 0
    while i < tris.length() {
      let (i0, i1, i2) = tris[i]
      let edges = [(i0, i1, i2), (i1, i2, i0), (i2, i0, i1)]
      let mut split_done = false
      for e = 0; e < 3; e = e + 1 {
        let (a, b, c) = edges[e]
        let pa = verts[a]
        let pb = verts[b]
        let ab = pb.sub(pa)
        let ab2 = ab.len2()
        if ab2 < 1.0e-12 {
          continue
        }
        for vid = 0; vid < verts.length(); vid = vid + 1 {
          if vid == a || vid == b || vid == c {
            continue
          }
          let pv = verts[vid]
          let av = pv.sub(pa)
          let t = av.dot(ab) / ab2
          if t <= 0.01 || t >= 0.99 {
            continue
          }
          let perp2 = av.cross(ab).len2() / ab2
          if perp2 < 1.0e-8 {
            tris[i] = (a, vid, c)
            tris.push((vid, b, c))
            splits += 1
            changed = true
            split_done = true
            break
          }
        }
        if split_done {
          break
        }
      }
      if !split_done {
        i += 1
      }
    }
  }
  splits
}

priv struct AdjEntry {
  face_id : Int
}

fn orient_manifold_bfs(
  verts : Array[Vec3],
  tris : Array[(Int, Int, Int)],
) -> Int {
  let nt = tris.length()
  if nt == 0 {
    return 0
  }
  let adj : @hashmap.HashMap[Int64, Array[AdjEntry]] = @hashmap.from_array([])
  for f = 0; f < nt; f = f + 1 {
    let (a, b, c) = tris[f]
    let es = [(a, b), (b, c), (c, a)]
    for k = 0; k < 3; k = k + 1 {
      let (u, v) = es[k]
      let key = undir_edge_key(u, v)
      let ent : AdjEntry = { face_id: f }
      match adj.get(key) {
        Some(arr) => arr.push(ent)
        None => adj.set(key, [ent])
      }
    }
  }

  let visited : Array[Bool] = Array::make(nt, false)
  let q : @deque.Deque[Int] = @deque.from_array([])
  let mut flips = 0

  for seed = 0; seed < nt; seed = seed + 1 {
    if visited[seed] {
      continue
    }
    visited[seed] = true
    q.push_back(seed)
    let comp : Array[Int] = []
    while !q.is_empty() {
      let f = match q.pop_front() {
        Some(x) => x
        None => break
      }
      comp.push(f)
      let (a, b, c) = tris[f]
      let es = [(a, b), (b, c), (c, a)]
      for k = 0; k < 3; k = k + 1 {
        let (u, v) = es[k]
        let key = undir_edge_key(u, v)
        match adj.get(key) {
          Some(nbrs) =>
            for j = 0; j < nbrs.length(); j = j + 1 {
              let nb = nbrs[j]
              if nb.face_id == f || visited[nb.face_id] {
                continue
              }
              visited[nb.face_id] = true
              // Check orientation of nb in current tris array:
              let (na, nbv, nc) = tris[nb.face_id]
              let same_dir = (na == u && nbv == v) ||
                (nbv == u && nc == v) ||
                (nc == u && na == v)
              if same_dir {
                tris[nb.face_id] = (na, nc, nbv)
                flips += 1
              }
              q.push_back(nb.face_id)
            }
          None => ()
        }
      }
    }

    // Ensure outward positive signed volume on component
    let mut vol6 = 0.0
    for k = 0; k < comp.length(); k = k + 1 {
      let (a, b, c) = tris[comp[k]]
      vol6 += verts[a].dot(verts[b].cross(verts[c]))
    }
    if vol6 < 0.0 {
      for k = 0; k < comp.length(); k = k + 1 {
        let fid = comp[k]
        let (a, b, c) = tris[fid]
        tris[fid] = (a, c, b)
        flips += 1
      }
    }
  }
  flips
}

fn build_winged_graph(
  coords : Array[Vec3],
  tris : Array[(Int, Int, Int)],
) -> (Array[WEVertex], Array[WEFace], Array[WEEdge]) {
  let verts : Array[WEVertex] = []
  for i = 0; i < coords.length(); i = i + 1 {
    verts.push({ id: i, pos: coords[i], edge: None })
  }
  let faces : Array[WEFace] = []
  let edges : Array[WEEdge] = []
  // Map directed half-edge (u -> v) to (WEEdge, is_left_side)
  let edge_map : @hashmap.HashMap[Int64, WEEdge] = @hashmap.from_array([])

  for fid = 0; fid < tris.length(); fid = fid + 1 {
    let (a, b, c) = tris[fid]
    let face : WEFace = { id: fid, edge: None }
    faces.push(face)

    let pairs = [(a, b), (b, c), (c, a)]
    let f_edges : Array[WEEdge] = []
    let f_is_left : Array[Bool] = []

    for k = 0; k < 3; k = k + 1 {
      let (u, v) = pairs[k]
      let ukey = undir_edge_key(u, v)
      match edge_map.get(ukey) {
        Some(we) => {
          // Existing edge: check if this traversal is u==v_start (left) or u==v_end (right)
          if we.v_start.id == u && we.v_end.id == v {
            we.f_left = Some(face)
            f_edges.push(we)
            f_is_left.push(true)
          } else {
            we.f_right = Some(face)
            f_edges.push(we)
            f_is_left.push(false)
          }
        }
        None => {
          let we : WEEdge = {
            id: edges.length(),
            v_start: verts[u],
            v_end: verts[v],
            f_left: Some(face),
            f_right: None,
            pred_left: None,
            succ_left: None,
            pred_right: None,
            succ_right: None,
          }
          edges.push(we)
          edge_map.set(ukey, we)
          verts[u].edge = Some(we)
          verts[v].edge = Some(we)
          f_edges.push(we)
          f_is_left.push(true)
        }
      }
    }

    face.edge = Some(f_edges[0])
    for k = 0; k < 3; k = k + 1 {
      let cur = f_edges[k]
      let nxt = f_edges[(k + 1) % 3]
      let prv = f_edges[(k + 2) % 3]
      if f_is_left[k] {
        cur.succ_left = Some(nxt)
        cur.pred_left = Some(prv)
      } else {
        cur.succ_right = Some(nxt)
        cur.pred_right = Some(prv)
      }
    }
  }
  (verts, faces, edges)
}

/// Extract closed boundary cycles and fill each hole with minimum-perimeter ear clipping.
fn fill_boundary_holes(
  coords : Array[Vec3],
  tris : Array[(Int, Int, Int)],
) -> (Int, Int) {
  let dir_set : @hashmap.HashMap[Int64, Bool] = @hashmap.from_array([])
  for i = 0; i < tris.length(); i = i + 1 {
    let (a, b, c) = tris[i]
    dir_set.set(dir_edge_key(a, b), true)
    dir_set.set(dir_edge_key(b, c), true)
    dir_set.set(dir_edge_key(c, a), true)
  }

  // Collect boundary directed edges (u -> v) whose twin (v -> u) does not exist
  // Note: the hole boundary traversal goes in the opposite direction (v -> u)!
  let hole_next : @hashmap.HashMap[Int, Array[Int]] = @hashmap.from_array([])
  let b_starts : Array[(Int, Int)] = []
  for i = 0; i < tris.length(); i = i + 1 {
    let (a, b, c) = tris[i]
    let es = [(a, b), (b, c), (c, a)]
    for k = 0; k < 3; k = k + 1 {
      let (u, v) = es[k]
      if !dir_set.contains(dir_edge_key(v, u)) {
        // Hole edge runs v -> u
        b_starts.push((v, u))
        match hole_next.get(v) {
          Some(arr) => arr.push(u)
          None => hole_next.set(v, [u])
        }
      }
    }
  }

  let used : @hashmap.HashMap[Int64, Bool] = @hashmap.from_array([])
  let mut holes = 0
  let mut added_tris = 0

  for i = 0; i < b_starts.length(); i = i + 1 {
    let (su, sv) = b_starts[i]
    if used.contains(dir_edge_key(su, sv)) {
      continue
    }
    let loop_v : Array[Int] = [su]
    used.set(dir_edge_key(su, sv), true)
    let mut cur = sv
    let mut guard_cnt = 0
    while cur != su && guard_cnt < 512 {
      guard_cnt += 1
      loop_v.push(cur)
      let mut found_next = -1
      match hole_next.get(cur) {
        Some(cands) =>
          for k = 0; k < cands.length(); k = k + 1 {
            let nxt = cands[k]
            if !used.contains(dir_edge_key(cur, nxt)) {
              found_next = nxt
              break
            }
          }
        None => ()
      }
      if found_next < 0 {
        break
      }
      used.set(dir_edge_key(cur, found_next), true)
      cur = found_next
    }
    if cur == su && loop_v.length() >= 3 {
      holes += 1
      // Minimum-perimeter greedy ear clipping on hole polygon loop_v
      let poly = loop_v.copy()
      while poly.length() > 3 {
        let m = poly.length()
        let mut best_k = 0
        let mut best_score = 1.0e30
        for k = 0; k < m; k = k + 1 {
          let ia = poly[(k + m - 1) % m]
          let ib = poly[k]
          let ic = poly[(k + 1) % m]
          let pa = coords[ia]
          let pb = coords[ib]
          let pc = coords[ic]
          let area = pb.sub(pa).cross(pc.sub(pa)).len()
          let diag = pc.sub(pa).len()
          let score = diag + 0.05 * area
          if score < best_score {
            best_score = score
            best_k = k
          }
        }
        let ia = poly[(best_k + m - 1) % m]
        let ib = poly[best_k]
        let ic = poly[(best_k + 1) % m]
        tris.push((ia, ib, ic))
        added_tris += 1
        let _ = poly.remove(best_k)
      }
      if poly.length() == 3 {
        tris.push((poly[0], poly[1], poly[2]))
        added_tris += 1
      }
    }
  }
  (holes, added_tris)
}

pub fn repair_triangle_soup(soup : Array[SoupTri]) -> WEMesh {
  let (coords, tris, welded_dups, removed_degen) = weld_and_clean(soup)
  let split_tjunctions = resolve_tjunctions(coords, tris)
  let flipped1 = orient_manifold_bfs(coords, tris)
  let (filled_holes, filled_tris) = fill_boundary_holes(coords, tris)
  let flipped2 = orient_manifold_bfs(coords, tris)
  let (verts, faces, edges) = build_winged_graph(coords, tris)
  {
    verts,
    faces,
    edges,
    welded_dups,
    removed_degen,
    split_tjunctions,
    flipped_faces: flipped1 + flipped2,
    filled_holes,
    filled_tris,
  }
}

pub fn WEMesh::verify_closed_manifold(self : WEMesh) -> (Bool, Double) {
  for i = 0; i < self.edges.length(); i = i + 1 {
    let e = self.edges[i]
    match (e.f_left, e.f_right) {
      (Some(_), Some(_)) => ()
      _ => return (false, 0.0)
    }
    match (e.pred_left, e.succ_left, e.pred_right, e.succ_right) {
      (Some(_), Some(_), Some(_), Some(_)) => ()
      _ => return (false, 0.0)
    }
  }
  let mut vol6 = 0.0
  for i = 0; i < self.faces.length(); i = i + 1 {
    let f = self.faces[i]
    let e0 = match f.edge {
      Some(e) => e
      None => return (false, 0.0)
    }
    let next_on_face = fn(e : WEEdge) -> WEEdge? {
      match e.f_left {
        Some(fl) => if fl.id == f.id { e.succ_left } else { e.succ_right }
        None => e.succ_right
      }
    }
    let v_of = fn(e : WEEdge) -> WEVertex {
      match e.f_left {
        Some(fl) => if fl.id == f.id { e.v_start } else { e.v_end }
        None => e.v_end
      }
    }
    let e1 = match next_on_face(e0) {
      Some(e) => e
      None => return (false, 0.0)
    }
    let e2 = match next_on_face(e1) {
      Some(e) => e
      None => return (false, 0.0)
    }
    let e3 = match next_on_face(e2) {
      Some(e) => e
      None => return (false, 0.0)
    }
    if e3.id != e0.id {
      return (false, 0.0)
    }
    let a = v_of(e0).pos
    let b = v_of(e1).pos
    let c = v_of(e2).pos
    vol6 += a.dot(b.cross(c))
  }
  let euler = self.verts.length() - self.edges.length() + self.faces.length()
  (euler == 2 && vol6 > 0.0, vol6 / 6.0)
}
