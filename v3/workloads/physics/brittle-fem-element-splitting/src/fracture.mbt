// ============================================================================
// O'Brien & Hodgins (1999) Separation Tensor & Adaptive Crack-Tip Tet Splitter
// Computes nodal tensile/compressive separation tensors, ranks over-stressed
// nodes via PriorityQueue, and cleanly subdivides straddling & neighbor tets
// along the maximum tensile fracture plane with conforming edge bisection.
// ============================================================================

priv struct FailureCandidate {
  node_id : Int
  stress : Double
  normal : Vec3
}

impl Eq for FailureCandidate with equal(self, other) {
  self.node_id == other.node_id && self.stress == other.stress
}

/// Max-heap order: highest principal separation stress first, deterministic node_id tie-break.
impl Compare for FailureCandidate with compare(self, other) {
  if self.stress != other.stress {
    self.stress.compare(other.stress)
  } else {
    other.node_id.compare(self.node_id)
  }
}

/// Packs an undirected edge (u, v) into a canonical Int64 key.
fn edge_key(u : Int, v : Int) -> Int64 {
  let a = if u < v { u } else { v }
  let b = if u < v { v } else { u }
  (a.to_int64() << 32) | (b.to_int64() & 0xffffffffL)
}

/// Computes the O'Brien & Hodgins nodal separation tensor for `nid` from all
/// incident active tetrahedra, returning `(separation_tensor, mean_stress)`.
fn compute_separation_tensor(mesh : TetMesh, nid : Int) -> (SymMat3, Double) {
  let nd = mesh.nodes[nid]
  let inc = nd.incident_tets
  let mut f_pos_total = Vec3::zero()
  let mut f_neg_total = Vec3::zero()
  let mut sum_m_pos = SymMat3::zero()
  let mut sum_m_neg = SymMat3::zero()
  let mut stress_acc = 0.0
  let mut active_inc = 0

  for k = 0; k < inc.length(); k = k + 1 {
    let tid = inc[k]
    let tet = mesh.tets[tid]
    if !tet.active || !tet.has_node(nid) {
      continue
    }
    active_inc = active_inc + 1
    if tet.max_principal > 0.0 {
      stress_acc = stress_acc + tet.max_principal
    }

    // Spectral decomposition of tet Cauchy stress into tensile (+) and compressive (-) parts
    let eig = tet.stress.eigen()
    let (sig_pos, sig_neg) = eig.split_tensile_compressive()

    // Shape-function gradient B_i for vertex nid in tet (unit area normal vector)
    let (o1, o2, o3) = tet.other_nodes(nid)
    let p1 = mesh.nodes[o1].pos
    let p2 = mesh.nodes[o2].pos
    let p3 = mesh.nodes[o3].pos
    let mut area_n = p2.sub(p1).cross(p3.sub(p1)).scale(0.5)
    // Orient outward away from opposite face toward nid
    let to_nid = nd.pos.sub(p1)
    if area_n.dot(to_nid) < 0.0 {
      area_n = area_n.scale(-1.0)
    }

    // Nodal traction force exerted on nid by this tet's tensile & compressive stress
    let fp = sig_pos.to_mat3().mul_vec(area_n)
    let fn_v = sig_neg.to_mat3().mul_vec(area_n)

    f_pos_total = f_pos_total.add(fp)
    f_neg_total = f_neg_total.add(fn_v)
    sum_m_pos = sum_m_pos.add(SymMat3::dir_tensor(fp))
    sum_m_neg = sum_m_neg.add(SymMat3::dir_tensor(fn_v))
  }

  if active_inc < 2 {
    return (SymMat3::zero(), 0.0)
  }

  // O'Brien & Hodgins Eq. 10:
  //   zeta = 0.5 * (-m(f+) + sum m(fj+) + m(f-) - sum m(fj-))
  let zeta = sum_m_pos
    .sub(SymMat3::dir_tensor(f_pos_total))
    .add(SymMat3::dir_tensor(f_neg_total))
    .sub(sum_m_neg)
    .scale(0.5)

  let mean_stress = stress_acc / active_inc.to_double()
  (zeta, mean_stress)
}

/// Gets or creates a split vertex along edge (u, v) intersected with fracture plane
/// `(origin, normal)`, caching in `edge_splits` so adjacent tets conform cleanly.
fn get_or_split_edge(
  mesh : TetMesh,
  u : Int,
  v : Int,
  origin : Vec3,
  normal : Vec3,
  edge_splits : @hashmap.HashMap[Int64, Int],
  new_gen : Int,
) -> (Int, Bool) {
  let key = edge_key(u, v)
  match edge_splits.get(key) {
    Some(existing) => (existing, false)
    None => {
      let nu = mesh.nodes[u]
      let nv = mesh.nodes[v]
      let du = normal.dot(nu.pos.sub(origin))
      let dv = normal.dot(nv.pos.sub(origin))
      let denom = du - dv
      let raw_t = if abs_d(denom) > 1.0e-12 { du / denom } else { 0.5 }
      // Clamp interpolation factor to prevent sliver tetrahedra
      let t = clamp_d(raw_t, 0.2, 0.8)
      let pos = nu.pos.lerp(nv.pos, t)
      let rest_pos = nu.rest_pos.lerp(nv.rest_pos, t)
      let vel = nu.vel.lerp(nv.vel, t)
      let fixed = nu.fixed && nv.fixed
      let mid = mesh.add_node(pos, rest_pos, vel, fixed, new_gen, -1)
      edge_splits.set(key, mid)
      mesh.edges_cut = mesh.edges_cut + 1
      (mid, true)
    }
  }
}

/// Conforming 1-to-2 edge bisection for any active neighbor tet sharing cut edge (u, v)
/// that does NOT contain the splitting node `skip_nid`.
fn bisect_edge_neighbors(
  mesh : TetMesh,
  u : Int,
  v : Int,
  mid : Int,
  skip_nid : Int,
  new_gen : Int,
) -> Unit {
  let inc_u = mesh.nodes[u].incident_tets.copy()
  for k = 0; k < inc_u.length(); k = k + 1 {
    let tid = inc_u[k]
    let tet = mesh.tets[tid]
    if !tet.active || tet.has_node(skip_nid) {
      continue
    }
    if tet.has_node(u) && tet.has_node(v) {
      // Find the other 2 vertices of this neighbor tet
      let verts = [tet.n0, tet.n1, tet.n2, tet.n3]
      let others : Array[Int] = []
      for i = 0; i < 4; i = i + 1 {
        if verts[i] != u && verts[i] != v {
          others.push(verts[i])
        }
      }
      if others.length() == 2 {
        let a = others[0]
        let b = others[1]
        tet.active = false
        let _ = mesh.add_tet(u, mid, a, b, new_gen)
        let _ = mesh.add_tet(mid, v, a, b, new_gen)
        mesh.tets_subdivided = mesh.tets_subdivided + 1
      }
    }
  }
}

/// Splits node `nid` cleanly along the fracture plane through `nodes[nid].pos`
/// with unit normal `plane_normal`, partitioning incident tetrahedra and
/// subdividing all straddling tetrahedra into conforming child tets.
fn split_node_along_plane(
  mesh : TetMesh,
  nid : Int,
  plane_normal : Vec3,
  max_crack_gen : Int,
) -> Bool {
  let nd = mesh.nodes[nid]
  if nd.fixed || nd.crack_gen >= max_crack_gen {
    return false
  }

  // Snapshot active incident tets
  let inc : Array[Int] = []
  for k = 0; k < nd.incident_tets.length(); k = k + 1 {
    let tid = nd.incident_tets[k]
    if mesh.tets[tid].active && mesh.tets[tid].has_node(nid) {
      inc.push(tid)
    }
  }
  if inc.length() < 2 {
    return false
  }

  let origin = nd.pos
  let n = plane_normal.normalized()

  // Verify the plane actually separates incident tets (both positive & negative sides present)
  let mut has_pos = false
  let mut has_neg = false
  for k = 0; k < inc.length(); k = k + 1 {
    let t = mesh.tets[inc[k]]
    let (a, b, c) = t.other_nodes(nid)
    let da = n.dot(mesh.nodes[a].pos.sub(origin))
    let db = n.dot(mesh.nodes[b].pos.sub(origin))
    let dc = n.dot(mesh.nodes[c].pos.sub(origin))
    if da >= 0.0 || db >= 0.0 || dc >= 0.0 {
      has_pos = true
    }
    if da < 0.0 || db < 0.0 || dc < 0.0 {
      has_neg = true
    }
  }
  if !has_pos || !has_neg {
    return false
  }

  // Clone node into negative half-space with tiny opening displacement
  let new_gen = nd.crack_gen + 1
  let eps_open = 1.0e-4
  let neg_pos = origin.sub(n.scale(eps_open))
  let pos_pos = origin.add(n.scale(eps_open))
  nd.pos = pos_pos
  let nid_neg = mesh.add_node(
    neg_pos,
    nd.rest_pos,
    nd.vel,
    false,
    new_gen,
    nd.orig_id,
  )

  if new_gen > mesh.max_crack_gen {
    mesh.max_crack_gen = new_gen
  }

  let edge_splits : @hashmap.HashMap[Int64, Int] = @hashmap.HashMap([], capacity=32)
  let newly_split_edges : Array[(Int, Int, Int)] = []

  for k = 0; k < inc.length(); k = k + 1 {
    let tid = inc[k]
    let tet = mesh.tets[tid]
    if !tet.active {
      continue
    }
    let (a, b, c) = tet.other_nodes(nid)
    let da = n.dot(mesh.nodes[a].pos.sub(origin))
    let db = n.dot(mesh.nodes[b].pos.sub(origin))
    let dc = n.dot(mesh.nodes[c].pos.sub(origin))
    let pa = da >= 0.0
    let pb = db >= 0.0
    let pc = dc >= 0.0

    if pa && pb && pc {
      // Pure positive side: stays attached to original nid
      continue
    } else if !pa && !pb && !pc {
      // Pure negative side: rewire from nid to nid_neg
      tet.replace_node(nid, nid_neg)
      mesh.nodes[nid_neg].incident_tets.push(tid)
      continue
    }

    // Straddling tet: 1 vertex on solo side, 2 vertices on pair side
    let (solo, solo_pos, p1, p2) = if pa != pb && pa != pc {
      (a, pa, b, c)
    } else if pb != pa && pb != pc {
      (b, pb, a, c)
    } else {
      (c, pc, a, b)
    }

    let (q1, created1) = get_or_split_edge(
      mesh, solo, p1, origin, n, edge_splits, new_gen,
    )
    if created1 {
      newly_split_edges.push((solo, p1, q1))
    }
    let (q2, created2) = get_or_split_edge(
      mesh, solo, p2, origin, n, edge_splits, new_gen,
    )
    if created2 {
      newly_split_edges.push((solo, p2, q2))
    }

    // Deactivate parent tet and construct 3 clean child tets separated across crack plane
    tet.active = false
    mesh.tets_subdivided = mesh.tets_subdivided + 1

    let nid_solo = if solo_pos { nid } else { nid_neg }
    let nid_pair = if solo_pos { nid_neg } else { nid }

    // Accumulate area of newly exposed fracture triangle (origin, q1, q2)
    let tri_area = 0.5 *
      mesh.nodes[q1].pos.sub(origin).cross(mesh.nodes[q2].pos.sub(origin)).norm()
    mesh.crack_area = mesh.crack_area + tri_area

    // Side 1 (solo vertex): 1 tetrahedron
    let _ = mesh.add_tet(nid_solo, solo, q1, q2, new_gen)

    // Side 2 (pair p1, p2): triangular prism split deterministically along canonical diagonal
    if p1 < p2 {
      let _ = mesh.add_tet(nid_pair, q1, q2, p1, new_gen)
      let _ = mesh.add_tet(nid_pair, q2, p2, p1, new_gen)
    } else {
      let _ = mesh.add_tet(nid_pair, q1, q2, p2, new_gen)
      let _ = mesh.add_tet(nid_pair, q1, p2, p1, new_gen)
    }
  }

  // Conforming bisection of any non-incident neighbor tets sharing the cut edges
  for e = 0; e < newly_split_edges.length(); e = e + 1 {
    let (u, v, mid) = newly_split_edges[e]
    bisect_edge_neighbors(mesh, u, v, mid, nid, new_gen)
  }

  mesh.nodes_split = mesh.nodes_split + 1
  true
}

/// Evaluates fracture criteria over all nodes using a typed function reference
/// `criterion(node, separation_tensor, mean_tet_stress) -> effective_failure_score`,
/// ranks failing nodes in a PriorityQueue, and executes up to `max_splits` crack-tip splits.
pub fn propagate_cracks(
  mesh : TetMesh,
  max_splits : Int,
  max_crack_gen : Int,
  criterion : (Node, SymMat3, Double) -> Double,
) -> Int {
  let pq : @priority_queue.PriorityQueue[FailureCandidate] = @priority_queue.PriorityQueue(
    [],
  )
  let toughness = mesh.material.toughness
  let nn = mesh.nodes.length()

  for i = 0; i < nn; i = i + 1 {
    let nd = mesh.nodes[i]
    if nd.fixed || nd.crack_gen >= max_crack_gen {
      continue
    }
    let (zeta, mean_sig) = compute_separation_tensor(mesh, i)
    let score = criterion(nd, zeta, mean_sig)
    if score > toughness {
      let eig = zeta.eigen()
      let normal = if eig.l0 > 1.0e-12 {
        eig.v0
      } else {
        // Fallback to max-stress incident tet principal direction
        let mut best_n = Vec3::new(1.0, 0.0, 0.0)
        let mut best_s = -1.0
        for k = 0; k < nd.incident_tets.length(); k = k + 1 {
          let tid = nd.incident_tets[k]
          let t = mesh.tets[tid]
          if t.active && t.max_principal > best_s {
            best_s = t.max_principal
            best_n = t.stress.eigen().v0
          }
        }
        best_n
      }
      pq.push({ node_id: i, stress: score, normal })
    }
  }

  let mut splits_done = 0
  while splits_done < max_splits {
    match pq.pop() {
      None => break
      Some(cand) =>
        if split_node_along_plane(
            mesh,
            cand.node_id,
            cand.normal,
            max_crack_gen,
          ) {
          splits_done = splits_done + 1
        }
    }
  }

  if splits_done > 0 {
    mesh.recompute_masses()
  }
  splits_done
}
