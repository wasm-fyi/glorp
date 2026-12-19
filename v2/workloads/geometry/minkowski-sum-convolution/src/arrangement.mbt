pub struct HalfEdge {
  u : Int
  v : Int
  mult : Int
  dir : Pt2
  mut next : Int
  mut rank : Int
  mut face : Int
}

pub struct FaceInfo {
  edges : Array[Int]
  area2 : Double
  mut winding : Int
  mut has_winding : Bool
}

pub struct MinkowskiResult {
  positive_area : Double
  outer_edges : Int
  hole_cycles : Int
  num_vertices : Int
  winding_consistent : Bool
}

fn dir_between_ratpts(u : RatPt, v : RatPt) -> Pt2 {
  let ddx = v.x.num * u.x.den - u.x.num * v.x.den
  let ddy = v.y.num * u.y.den - u.y.num * v.y.den
  let sx = ddx * (v.y.den * u.y.den)
  let sy = ddy * (v.x.den * u.x.den)
  let g = gcd_i64(sx, sy)
  { x: sx / g, y: sy / g }
}

pub fn extract_minkowski_faces(segs : Array[Seg]) -> MinkowskiResult {
  let num_segs = segs.length()
  let ts : Array[Array[Rat]] = []
  let r0 = rat_make(0L, 1L)
  let r1 = rat_make(1L, 1L)
  for _i = 0; _i < num_segs; _i = _i + 1 {
    ts.push([r0, r1])
  }

  // Pairwise exact rational segment intersection & collinear overlap splitting
  for i = 0; i < num_segs; i = i + 1 {
    let ax = segs[i].a.x; let ay = segs[i].a.y
    let bx = segs[i].b.x; let by = segs[i].b.y
    let d1x = bx - ax; let d1y = by - ay
    for j = i + 1; j < num_segs; j = j + 1 {
      let cx = segs[j].a.x; let cy = segs[j].a.y
      let dx = segs[j].b.x; let dy = segs[j].b.y
      let d2x = dx - cx; let d2y = dy - cy
      let den = cross_i64(d1x, d1y, d2x, d2y)
      let rx = cx - ax; let ry = cy - ay
      if den != 0L {
        let t = rat_make(cross_i64(rx, ry, d2x, d2y), den)
        let u = rat_make(cross_i64(rx, ry, d1x, d1y), den)
        if t.num >= 0L && t.num <= t.den && u.num >= 0L && u.num <= u.den {
          ts[i].push(t)
          ts[j].push(u)
        }
      } else if cross_i64(rx, ry, d1x, d1y) == 0L {
        let l1 = d1x * d1x + d1y * d1y
        if l1 > 0L {
          let tc = rat_make((cx - ax) * d1x + (cy - ay) * d1y, l1)
          let td = rat_make((dx - ax) * d1x + (dy - ay) * d1y, l1)
          if tc.num >= 0L && tc.num <= tc.den { ts[i].push(tc) }
          if td.num >= 0L && td.num <= td.den { ts[i].push(td) }
        }
        let l2 = d2x * d2x + d2y * d2y
        if l2 > 0L {
          let ua = rat_make((ax - cx) * d2x + (ay - cy) * d2y, l2)
          let ub = rat_make((bx - cx) * d2x + (by - cy) * d2y, l2)
          if ua.num >= 0L && ua.num <= ua.den { ts[j].push(ua) }
          if ub.num >= 0L && ub.num <= ub.den { ts[j].push(ub) }
        }
      }
    }
  }

  let pt_map : Map[RatPt, Int] = Map([], capacity=num_segs * 2)
  let pt_list : Array[RatPt] = []
  let get_pt = fn(xn : Int64, xd : Int64, yn : Int64, yd : Int64) -> Int {
    let rp : RatPt = { x: rat_make(xn, xd), y: rat_make(yn, yd) }
    match pt_map.get(rp) {
      Some(id) => id
      None => {
        let id = pt_list.length()
        pt_list.push(rp)
        pt_map[rp] = id
        id
      }
    }
  }

  let edge_mult : Map[UInt64, Int] = Map([], capacity=num_segs * 4)
  let edge_pairs : Array[(Int, Int)] = []
  let pair_key = fn(u : Int, v : Int) -> UInt64 {
    (u.to_uint64() << 32) | v.to_uint64()
  }

  for i = 0; i < num_segs; i = i + 1 {
    let ax = segs[i].a.x; let ay = segs[i].a.y
    let dx = segs[i].b.x - ax; let dy = segs[i].b.y - ay
    let arr = ts[i]
    arr.sort_by(fn(p, q) { rat_cmp(p, q) })

    // Deduplicate sorted parameters
    let vids : Array[Int] = []
    for k = 0; k < arr.length(); k = k + 1 {
      if k > 0 && rat_cmp(arr[k], arr[k - 1]) == 0 {
        continue
      }
      let tr = arr[k]
      vids.push(get_pt(ax * tr.den + dx * tr.num, tr.den, ay * tr.den + dy * tr.num, tr.den))
    }

    for k = 0; k < vids.length() - 1; k = k + 1 {
      let u = vids[k]
      let v = vids[k + 1]
      if u != v {
        let kf = pair_key(u, v)
        let kr = pair_key(v, u)
        if !edge_mult.contains(kf) && !edge_mult.contains(kr) {
          edge_pairs.push((u, v))
        }
        edge_mult[kf] = edge_mult.get_or_default(kf, 0) + 1
        edge_mult[kr] = edge_mult.get_or_default(kr, 0) - 1
      }
    }
  }

  // Build DCEL half-edges for edges with non-zero net multiplicity
  let half_edges : Array[HalfEdge] = []
  let out_edges : Array[Array[Int]] = []
  for _v = 0; _v < pt_list.length(); _v = _v + 1 {
    out_edges.push([])
  }

  for ep = 0; ep < edge_pairs.length(); ep = ep + 1 {
    let (u, v) = edge_pairs[ep]
    let m = edge_mult.get_or_default(pair_key(u, v), 0)
    if m == 0 {
      continue
    }
    let dir_uv = dir_between_ratpts(pt_list[u], pt_list[v])
    let id_fwd = half_edges.length()
    half_edges.push({ u, v, mult: m, dir: dir_uv, next: -1, rank: 0, face: -1 })
    let id_rev = half_edges.length()
    half_edges.push({
      u: v,
      v: u,
      mult: -m,
      dir: { x: -dir_uv.x, y: -dir_uv.y },
      next: -1,
      rank: 0,
      face: -1,
    })
    out_edges[u].push(id_fwd)
    out_edges[v].push(id_rev)
  }

  // Sort outgoing half-edges CCW around every vertex
  for v = 0; v < out_edges.length(); v = v + 1 {
    let lst = out_edges[v]
    if lst.length() > 1 {
      lst.sort_by(fn(a, b) { cmp_dir_ccw(half_edges[a].dir, half_edges[b].dir) })
    }
    for r = 0; r < lst.length(); r = r + 1 {
      half_edges[lst[r]].rank = r
    }
  }

  // Link next half-edge around each left face
  for he_id = 0; he_id < half_edges.length(); he_id = he_id + 1 {
    let twin = he_id ^ 1
    let v = half_edges[he_id].v
    let lst = out_edges[v]
    let r = half_edges[twin].rank
    let prev_r = (r + lst.length() - 1) % lst.length()
    half_edges[he_id].next = lst[prev_r]
  }

  // Extract face cycles
  let faces : Array[FaceInfo] = []
  for he_id = 0; he_id < half_edges.length(); he_id = he_id + 1 {
    if half_edges[he_id].face != -1 {
      continue
    }
    let fid = faces.length()
    let cyc : Array[Int] = []
    let mut cur = he_id
    let mut area2 = 0.0
    while true {
      half_edges[cur].face = fid
      cyc.push(cur)
      let pu = pt_list[half_edges[cur].u]
      let pv = pt_list[half_edges[cur].v]
      let ux = rat_to_double(pu.x); let uy = rat_to_double(pu.y)
      let vx = rat_to_double(pv.x); let vy = rat_to_double(pv.y)
      area2 = area2 + (ux * vy - vx * uy)
      cur = half_edges[cur].next
      if cur == he_id {
        break
      }
    }
    faces.push({ edges: cyc, area2, winding: 0, has_winding: false })
  }

  if faces.length() == 0 {
    return {
      positive_area: 0.0,
      outer_edges: 0,
      hole_cycles: 0,
      num_vertices: pt_list.length(),
      winding_consistent: true,
    }
  }

  // Propagate exact winding numbers across each connected DCEL component.
  // For disconnected components (e.g. an isolated interior hole), seed its outer face
  // using an exact vertical ray-cast winding count against all convolution segments!
  let mut consistent = true
  let mut outer_fid = 0
  let mut min_area2 = faces[0].area2
  for f = 1; f < faces.length(); f = f + 1 {
    if faces[f].area2 < min_area2 {
      min_area2 = faces[f].area2
      outer_fid = f
    }
  }

  // Seed global unbounded outer face with winding = 0
  faces[outer_fid].winding = 0
  faces[outer_fid].has_winding = true

  let bfs_from = fn(start_f : Int) -> Unit {
    let q : Array[Int] = [start_f]
    let mut head = 0
    while head < q.length() {
      let f = q[head]
      head = head + 1
      let wf = faces[f].winding
      let fedges = faces[f].edges
      for i = 0; i < fedges.length(); i = i + 1 {
        let he_id = fedges[i]
        let twin = he_id ^ 1
        let nf = half_edges[twin].face
        let nw = wf + half_edges[twin].mult
        if !faces[nf].has_winding {
          faces[nf].winding = nw
          faces[nf].has_winding = true
          q.push(nf)
        } else if faces[nf].winding != nw {
          consistent = false
        }
      }
    }
  }

  bfs_from(outer_fid)

  // Handle any disconnected components (like detached interior hole loops)
  for f = 0; f < faces.length(); f = f + 1 {
    if faces[f].has_winding {
      continue
    }
    // Find the leftmost vertex of this face (guaranteed on the outer boundary of its component)
    // and compute its winding relative to all segments via +Y ray test from just left/below.
    // Wait: find the minimum-area2 face in this unvisited component, take a midpoint of one of its edges,
    // or take its leftmost vertex `p_min` and evaluate winding of `(p_min.x - 1/1000000, p_min.y)`.
    let mut best_f = f
    let mut best_a = faces[f].area2
    for g = f + 1; g < faces.length(); g = g + 1 {
      if !faces[g].has_winding && faces[g].area2 < best_a {
        best_a = faces[g].area2
        best_f = g
      }
    }
    let e0 = faces[best_f].edges[0]
    let p_ref = pt_list[half_edges[e0].u]
    // Slightly below & left of p_ref for clean non-collinear ray test in +X direction
    let qx = rat_to_double(p_ref.x) - 1.0e-7
    let qy = rat_to_double(p_ref.y) - 1.0e-7
    let mut w_ext = 0
    for s = 0; s < num_segs; s = s + 1 {
      let ax = segs[s].a.x.to_double(); let ay = segs[s].a.y.to_double()
      let bx = segs[s].b.x.to_double(); let by = segs[s].b.y.to_double()
      if ay <= qy {
        if by > qy {
          let side = (bx - ax) * (qy - ay) - (qx - ax) * (by - ay)
          if side > 0.0 { w_ext = w_ext + 1 }
        }
      } else if by <= qy {
        let side = (bx - ax) * (qy - ay) - (qx - ax) * (by - ay)
        if side < 0.0 { w_ext = w_ext - 1 }
      }
    }
    faces[best_f].winding = w_ext
    faces[best_f].has_winding = true
    bfs_from(best_f)
  }

  let mut pos_area2 = 0.0
  let mut outer_edges = 0
  let mut hole_cycles = 0
  for f = 0; f < faces.length(); f = f + 1 {
    if faces[f].winding > 0 {
      pos_area2 = pos_area2 + faces[f].area2
    } else if faces[f].winding == 0 && f != outer_fid && faces[f].area2 > 0.0 {
      hole_cycles = hole_cycles + 1
    }
    let fedges = faces[f].edges
    for i = 0; i < fedges.length(); i = i + 1 {
      let he_id = fedges[i]
      let twin = he_id ^ 1
      let rf = half_edges[twin].face
      if faces[f].winding > 0 && faces[rf].winding == 0 {
        outer_edges = outer_edges + 1
      }
    }
  }

  {
    positive_area: pos_area2 * 0.5,
    outer_edges,
    hole_cycles,
    num_vertices: pt_list.length(),
    winding_consistent: consistent,
  }
}
