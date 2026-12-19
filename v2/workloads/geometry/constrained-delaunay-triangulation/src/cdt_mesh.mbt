// Flat half-edge index representation:
// Each triangle `t` has 3 vertices `v[3*t + 0..2]` (CCW)
// and 3 opposite half-edges `adj[3*t + e]` where half-edge `3*t + e`
// represents directed edge `v[3*t + e] -> v[3*t + (e+1)%3]`.
// `constr[3*t + e]` marks constrained boundary/hole edges.
pub struct CDTMesh {
  pts : Array[Point]
  v : Array[Int]
  adj : Array[Int]
  constr : Array[Bool]
  vert_he : Array[Int]
  num_tris : Ref[Int]
  flips_delaunay : Ref[Int]
  flips_constraint : Ref[Int]
}

fn next_he(he : Int) -> Int {
  let t = he / 3
  let e = he % 3
  t * 3 + (e + 1) % 3
}

fn prev_he(he : Int) -> Int {
  let t = he / 3
  let e = he % 3
  t * 3 + (e + 2) % 3
}

fn link_adj(adj : Array[Int], a : Int, b : Int) -> Unit {
  if a >= 0 {
    adj[a] = b
  }
  if b >= 0 {
    adj[b] = a
  }
}

fn add_tri(mesh : CDTMesh, v0 : Int, v1 : Int, v2 : Int) -> Int {
  let t = mesh.num_tris.val
  mesh.num_tris.val = t + 1
  mesh.v.push(v0)
  mesh.v.push(v1)
  mesh.v.push(v2)
  mesh.adj.push(-1)
  mesh.adj.push(-1)
  mesh.adj.push(-1)
  mesh.constr.push(false)
  mesh.constr.push(false)
  mesh.constr.push(false)
  mesh.vert_he[v0] = t * 3 + 0
  mesh.vert_he[v1] = t * 3 + 1
  mesh.vert_he[v2] = t * 3 + 2
  t
}

// Flip half-edge `he` (b -> c) between t1=(a, b, c) and t2=(d, c, b) to (a, d).
fn flip_edge(mesh : CDTMesh, he : Int) -> Int {
  let opp = mesh.adj[he]
  let he_ca = next_he(he)
  let he_ab = prev_he(he)
  let opp_bd = next_he(opp)
  let opp_dc = prev_he(opp)

  let a = mesh.v[he_ab]
  let b = mesh.v[he]
  let c = mesh.v[he_ca]
  let d = mesh.v[opp_dc]

  let adj_ca = mesh.adj[he_ca]
  let adj_ab = mesh.adj[he_ab]
  let adj_bd = mesh.adj[opp_bd]
  let adj_dc = mesh.adj[opp_dc]

  let con_ca = mesh.constr[he_ca]
  let con_ab = mesh.constr[he_ab]
  let con_bd = mesh.constr[opp_bd]
  let con_dc = mesh.constr[opp_dc]

  let t1 = he / 3
  let t2 = opp / 3

  // t1 = (b, d, a): e0=(b->d), e1=(d->a), e2=(a->b)
  mesh.v[t1 * 3 + 0] = b
  mesh.v[t1 * 3 + 1] = d
  mesh.v[t1 * 3 + 2] = a
  mesh.constr[t1 * 3 + 0] = con_bd
  mesh.constr[t1 * 3 + 1] = false
  mesh.constr[t1 * 3 + 2] = con_ab

  // t2 = (c, a, d): e0=(c->a), e1=(a->d), e2=(d->c)
  mesh.v[t2 * 3 + 0] = c
  mesh.v[t2 * 3 + 1] = a
  mesh.v[t2 * 3 + 2] = d
  mesh.constr[t2 * 3 + 0] = con_ca
  mesh.constr[t2 * 3 + 1] = false
  mesh.constr[t2 * 3 + 2] = con_dc

  link_adj(mesh.adj, t1 * 3 + 0, adj_bd)
  link_adj(mesh.adj, t1 * 3 + 2, adj_ab)
  link_adj(mesh.adj, t2 * 3 + 0, adj_ca)
  link_adj(mesh.adj, t2 * 3 + 2, adj_dc)
  link_adj(mesh.adj, t1 * 3 + 1, t2 * 3 + 1)

  mesh.vert_he[b] = t1 * 3 + 0
  mesh.vert_he[d] = t1 * 3 + 1
  mesh.vert_he[a] = t1 * 3 + 2
  mesh.vert_he[c] = t2 * 3 + 0

  t1 * 3 + 1
}

// Find directed half-edge (u -> v) in O(deg(u)) via vert_he[u]
fn find_directed_edge(mesh : CDTMesh, u : Int, v : Int) -> Int {
  let start = mesh.vert_he[u]
  if start >= 0 && mesh.v[start] == u {
    let mut cur = start
    for _i = 0; _i < 128; _i = _i + 1 {
      if mesh.v[next_he(cur)] == v {
        return cur
      }
      let opp = mesh.adj[prev_he(cur)]
      if opp < 0 || opp == start {
        break
      }
      cur = opp
    }
    cur = start
    for _i = 0; _i < 128; _i = _i + 1 {
      if mesh.v[next_he(cur)] == v {
        return cur
      }
      let opp = mesh.adj[cur]
      if opp < 0 {
        break
      }
      let nxt = next_he(opp)
      if nxt == start {
        break
      }
      cur = nxt
    }
  }
  for he = 0; he < mesh.num_tris.val * 3; he = he + 1 {
    if mesh.v[he] == u && mesh.v[next_he(he)] == v {
      return he
    }
  }
  -1
}

fn locate_triangle(mesh : CDTMesh, p : Point, start_tri : Int) -> Int {
  let mut t = start_tri
  let max_steps = mesh.num_tris.val + 10
  for _step = 0; _step < max_steps; _step = _step + 1 {
    let mut moved = false
    for e = 0; e < 3; e = e + 1 {
      let a = mesh.pts[mesh.v[t * 3 + e]]
      let b = mesh.pts[mesh.v[t * 3 + (e + 1) % 3]]
      if orient(a, b, p) < -1.0e-12 {
        let nxt = mesh.adj[t * 3 + e]
        if nxt >= 0 {
          t = nxt / 3
          moved = true
          break
        }
      }
    }
    if !moved {
      return t
    }
  }
  for ti = 0; ti < mesh.num_tris.val; ti = ti + 1 {
    let p0 = mesh.pts[mesh.v[ti * 3 + 0]]
    let p1 = mesh.pts[mesh.v[ti * 3 + 1]]
    let p2 = mesh.pts[mesh.v[ti * 3 + 2]]
    if orient(p0, p1, p) >= -1.0e-11 &&
       orient(p1, p2, p) >= -1.0e-11 &&
       orient(p2, p0, p) >= -1.0e-11 {
      return ti
    }
  }
  0
}

fn legalize_edge_pairs(mesh : CDTMesh, queue : Array[(Int, Int)]) -> Unit {
  let mut head = 0
  while head < queue.length() {
    let (eu, ev) = queue[head]
    head = head + 1
    let he = find_directed_edge(mesh, eu, ev)
    if he < 0 || mesh.constr[he] {
      continue
    }
    let opp = mesh.adj[he]
    if opp < 0 {
      continue
    }
    let a_idx = mesh.v[prev_he(he)]
    let b_idx = mesh.v[he]
    let c_idx = mesh.v[next_he(he)]
    let d_idx = mesh.v[prev_he(opp)]
    if incircle(
         mesh.pts[a_idx],
         mesh.pts[b_idx],
         mesh.pts[c_idx],
         mesh.pts[d_idx],
       ) > 1.0e-10 {
      ignore(flip_edge(mesh, he))
      mesh.flips_delaunay.val = mesh.flips_delaunay.val + 1
      queue.push((b_idx, d_idx))
      queue.push((d_idx, c_idx))
      queue.push((c_idx, a_idx))
      queue.push((a_idx, b_idx))
    }
  }
}

pub fn build_delaunay_cdt(spec : DomainSpec) -> CDTMesh {
  let n_total = spec.pts.length() + 3
  let pts : Array[Point] = Array(capacity=n_total)
  pts.push(pt(-2000.0, -2000.0))
  pts.push(pt(4000.0, -2000.0))
  pts.push(pt(1000.0, 4000.0))
  for i = 0; i < spec.pts.length(); i = i + 1 {
    pts.push(spec.pts[i])
  }

  let mesh : CDTMesh = {
    pts,
    v: [],
    adj: [],
    constr: [],
    vert_he: Array::make(n_total, -1),
    num_tris: Ref(0),
    flips_delaunay: Ref(0),
    flips_constraint: Ref(0),
  }
  ignore(add_tri(mesh, 0, 1, 2))

  let mut hint_tri = 0
  let queue : Array[(Int, Int)] = Array(capacity=64)
  for pid = 3; pid < pts.length(); pid = pid + 1 {
    let p = pts[pid]
    let t = locate_triangle(mesh, p, hint_tri)
    let v0 = mesh.v[t * 3 + 0]
    let v1 = mesh.v[t * 3 + 1]
    let v2 = mesh.v[t * 3 + 2]
    let adj0 = mesh.adj[t * 3 + 0]
    let adj1 = mesh.adj[t * 3 + 1]
    let adj2 = mesh.adj[t * 3 + 2]

    let t1 = add_tri(mesh, v1, v2, pid)
    let t2 = add_tri(mesh, v2, v0, pid)

    mesh.v[t * 3 + 0] = v0
    mesh.v[t * 3 + 1] = v1
    mesh.v[t * 3 + 2] = pid
    mesh.vert_he[v0] = t * 3 + 0
    mesh.vert_he[v1] = t * 3 + 1
    mesh.vert_he[pid] = t * 3 + 2

    link_adj(mesh.adj, t * 3 + 0, adj0)
    link_adj(mesh.adj, t1 * 3 + 0, adj1)
    link_adj(mesh.adj, t2 * 3 + 0, adj2)

    link_adj(mesh.adj, t * 3 + 1, t1 * 3 + 2)
    link_adj(mesh.adj, t1 * 3 + 1, t2 * 3 + 2)
    link_adj(mesh.adj, t2 * 3 + 1, t * 3 + 2)

    queue.clear()
    queue.push((v0, v1))
    queue.push((v1, v2))
    queue.push((v2, v0))
    legalize_edge_pairs(mesh, queue)
    hint_tri = t
  }

  for ci = 0; ci < spec.constraints.length(); ci = ci + 1 {
    let (raw_u, raw_v) = spec.constraints[ci]
    enforce_segment_sloan(mesh, raw_u + 3, raw_v + 3)
  }
  mesh
}

fn mark_edge_constrained(mesh : CDTMesh, u : Int, v : Int) -> Bool {
  let he = find_directed_edge(mesh, u, v)
  if he < 0 {
    return false
  }
  mesh.constr[he] = true
  let opp = mesh.adj[he]
  if opp >= 0 {
    mesh.constr[opp] = true
  }
  true
}

fn enforce_segment_sloan(mesh : CDTMesh, u : Int, v : Int) -> Unit {
  if mark_edge_constrained(mesh, u, v) {
    return
  }

  let pu = mesh.pts[u]
  let pv = mesh.pts[v]

  // Walk from u to v collecting crossing edge vertex pairs (ea, eb)
  let cross_q : Array[(Int, Int)] = []
  let mut cur_tri = -1
  for ti = 0; ti < mesh.num_tris.val; ti = ti + 1 {
    for e = 0; e < 3; e = e + 1 {
      let he = ti * 3 + e
      if mesh.v[he] == u {
        let a_idx = mesh.v[next_he(he)]
        let b_idx = mesh.v[prev_he(he)]
        if a_idx == v || b_idx == v {
          ignore(mark_edge_constrained(mesh, u, v))
          return
        }
        if orient(pu, mesh.pts[a_idx], pv) >= -1.0e-11 &&
           orient(pu, pv, mesh.pts[b_idx]) >= -1.0e-11 {
          if segments_properly_cross(pu, pv, mesh.pts[a_idx], mesh.pts[b_idx]) {
            cross_q.push((a_idx, b_idx))
            let nx = mesh.adj[next_he(he)]
            cur_tri = if nx >= 0 { nx / 3 } else { -1 }
            break
          }
        }
      }
    }
    if cross_q.length() > 0 {
      break
    }
  }

  let mut prev_a = -1
  let mut prev_b = -1
  if cross_q.length() > 0 {
    let (a0, b0) = cross_q[0]
    prev_a = a0
    prev_b = b0
  }

  let max_walk = mesh.num_tris.val + 10
  for _w = 0; _w < max_walk; _w = _w + 1 {
    if cur_tri < 0 {
      break
    }
    let mut reached_v = false
    for e = 0; e < 3; e = e + 1 {
      if mesh.v[cur_tri * 3 + e] == v {
        reached_v = true
        break
      }
    }
    if reached_v {
      break
    }
    let mut advanced = false
    for e = 0; e < 3; e = e + 1 {
      let he = cur_tri * 3 + e
      let ea = mesh.v[he]
      let eb = mesh.v[next_he(he)]
      if (ea == prev_a && eb == prev_b) || (ea == prev_b && eb == prev_a) {
        continue
      }
      if segments_properly_cross(pu, pv, mesh.pts[ea], mesh.pts[eb]) {
        cross_q.push((ea, eb))
        prev_a = ea
        prev_b = eb
        let nx = mesh.adj[he]
        cur_tri = if nx >= 0 { nx / 3 } else { -1 }
        advanced = true
        break
      }
    }
    if !advanced {
      break
    }
  }

  // Flip crossing edges in FIFO order whenever they form a strictly convex quad
  let new_edges : Array[(Int, Int)] = []
  let mut iters = 0
  let mut idx = 0
  while idx < cross_q.length() && iters < 10000 {
    iters = iters + 1
    let (ea, eb) = cross_q[idx]
    idx = idx + 1
    let he = find_directed_edge(mesh, ea, eb)
    if he < 0 {
      continue
    }
    let opp = mesh.adj[he]
    if opp < 0 {
      continue
    }
    let va = mesh.v[prev_he(he)]
    let vb = mesh.v[he]
    let vc = mesh.v[next_he(he)]
    let vd = mesh.v[prev_he(opp)]

    if segments_properly_cross(
         mesh.pts[va],
         mesh.pts[vd],
         mesh.pts[vb],
         mesh.pts[vc],
       ) {
      ignore(flip_edge(mesh, he))
      mesh.flips_constraint.val = mesh.flips_constraint.val + 1
      if (va == u && vd == v) || (va == v && vd == u) {
        ignore(mark_edge_constrained(mesh, u, v))
      } else if segments_properly_cross(pu, pv, mesh.pts[va], mesh.pts[vd]) {
        cross_q.push((va, vd))
      } else {
        new_edges.push((va, vd))
      }
    } else {
      cross_q.push((ea, eb))
    }
  }

  ignore(mark_edge_constrained(mesh, u, v))

  // Restore constrained Delaunay property on non-constrained newly created edges
  let mut changed = true
  let mut pass = 0
  while changed && pass < 20 {
    changed = false
    pass = pass + 1
    for i = 0; i < new_edges.length(); i = i + 1 {
      let (ea, eb) = new_edges[i]
      if (ea == u && eb == v) || (ea == v && eb == u) {
        continue
      }
      let he = find_directed_edge(mesh, ea, eb)
      if he < 0 || mesh.constr[he] {
        continue
      }
      let opp = mesh.adj[he]
      if opp < 0 {
        continue
      }
      let va = mesh.v[prev_he(he)]
      let vb = mesh.v[he]
      let vc = mesh.v[next_he(he)]
      let vd = mesh.v[prev_he(opp)]
      if incircle(mesh.pts[va], mesh.pts[vb], mesh.pts[vc], mesh.pts[vd]) >
         1.0e-10 {
        ignore(flip_edge(mesh, he))
        mesh.flips_delaunay.val = mesh.flips_delaunay.val + 1
        new_edges[i] = (va, vd)
        changed = true
      }
    }
  }
}

pub struct CDTStats {
  interior_tris : Int
  exterior_tris : Int
  interior_area : Double
  min_angle_proxy : Double
  flips_delaunay : Int
  flips_constraint : Int
}

pub fn analyze_and_verify_cdt(mesh : CDTMesh, spec : DomainSpec) -> (Bool, CDTStats) {
  let nt = mesh.num_tris.val
  let exterior : Array[Bool] = Array::make(nt, false)
  let bfs : Array[Int] = Array(capacity=nt)

  for ti = 0; ti < nt; ti = ti + 1 {
    let v0 = mesh.v[ti * 3 + 0]
    let v1 = mesh.v[ti * 3 + 1]
    let v2 = mesh.v[ti * 3 + 2]
    if v0 < 3 || v1 < 3 || v2 < 3 {
      exterior[ti] = true
      bfs.push(ti)
    }
  }

  let mut head = 0
  while head < bfs.length() {
    let t = bfs[head]
    head = head + 1
    for e = 0; e < 3; e = e + 1 {
      let he = t * 3 + e
      if mesh.constr[he] {
        continue
      }
      let opp = mesh.adj[he]
      if opp >= 0 {
        let nt_id = opp / 3
        if !exterior[nt_id] {
          exterior[nt_id] = true
          bfs.push(nt_id)
        }
      }
    }
  }

  // Seed BFS from any triangle whose centroid lies inside a hole or outside outer boundary
  for ti = 0; ti < nt; ti = ti + 1 {
    if exterior[ti] {
      continue
    }
    let a = mesh.pts[mesh.v[ti * 3 + 0]]
    let b = mesh.pts[mesh.v[ti * 3 + 1]]
    let c = mesh.pts[mesh.v[ti * 3 + 2]]
    let cen = pt((a.x + b.x + c.x) / 3.0, (a.y + b.y + c.y) / 3.0)
    let mut in_hole = false
    for hi = 0; hi < spec.holes.length(); hi = hi + 1 {
      if point_in_poly(cen, spec.pts, spec.holes[hi]) {
        in_hole = true
        break
      }
    }
    if in_hole || !point_in_poly(cen, spec.pts, spec.outer) {
      exterior[ti] = true
      bfs.push(ti)
      while head < bfs.length() {
        let t = bfs[head]
        head = head + 1
        for e = 0; e < 3; e = e + 1 {
          let he = t * 3 + e
          if mesh.constr[he] {
            continue
          }
          let opp = mesh.adj[he]
          if opp >= 0 {
            let nt_id = opp / 3
            if !exterior[nt_id] {
              exterior[nt_id] = true
              bfs.push(nt_id)
            }
          }
        }
      }
    }
  }

  for ci = 0; ci < spec.constraints.length(); ci = ci + 1 {
    let (u, v) = spec.constraints[ci]
    if find_directed_edge(mesh, u + 3, v + 3) < 0 {
      return (
        false,
        {
          interior_tris: 0,
          exterior_tris: 0,
          interior_area: 0.0,
          min_angle_proxy: 0.0,
          flips_delaunay: mesh.flips_delaunay.val,
          flips_constraint: mesh.flips_constraint.val,
        },
      )
    }
  }

  let mut int_tris = 0
  let mut ext_tris = 0
  let mut total_area = 0.0
  let mut min_q = 1.0e9

  for ti = 0; ti < nt; ti = ti + 1 {
    if exterior[ti] {
      ext_tris = ext_tris + 1
      continue
    }
    let a = mesh.pts[mesh.v[ti * 3 + 0]]
    let b = mesh.pts[mesh.v[ti * 3 + 1]]
    let c = mesh.pts[mesh.v[ti * 3 + 2]]
    let area = orient(a, b, c) * 0.5
    if area <= 1.0e-9 {
      return (
        false,
        {
          interior_tris: int_tris,
          exterior_tris: ext_tris,
          interior_area: total_area,
          min_angle_proxy: min_q,
          flips_delaunay: mesh.flips_delaunay.val,
          flips_constraint: mesh.flips_constraint.val,
        },
      )
    }
    int_tris = int_tris + 1
    total_area = total_area + area
    let lsum = dist2(a, b) + dist2(b, c) + dist2(c, a)
    let q = 4.0 * 1.7320508075688772 * area / lsum
    if q < min_q {
      min_q = q
    }
  }

  let area_diff = (total_area - spec.expected_area).abs()
  let ok = area_diff < 1.0e-3
  (
    ok,
    {
      interior_tris: int_tris,
      exterior_tris: ext_tris,
      interior_area: total_area,
      min_angle_proxy: min_q,
      flips_delaunay: mesh.flips_delaunay.val,
      flips_constraint: mesh.flips_constraint.val,
    },
  )
}
