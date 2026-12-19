// Hoppe Progressive Mesh (SIGGRAPH 1996): Collapse Sequence & Invertible VSplit Stream

pub struct VSplitRecord {
  kept_v : Int
  removed_v : Int
  old_pos_s : Vec3
  old_pos_t : Vec3
  new_pos : Vec3
  fl_id : Int
  fl_verts : (Int, Int, Int)
  fr_id : Int
  fr_verts : (Int, Int, Int)
  reassigned_faces : Array[Int]
  collapse_error : Double
}

priv struct CollapseCandidate {
  error : Double
  u : Int
  v : Int
  ver_u : Int
  ver_v : Int
  opt_pos : Vec3
}

impl Eq for CollapseCandidate with equal(self, other) {
  self.error == other.error && self.u == other.u && self.v == other.v
}

impl Compare for CollapseCandidate with compare(self, other) {
  // Reverse ordering so PriorityQueue (max-heap) pops SMALLEST QEM error first!
  if self.error > other.error {
    -1
  } else if self.error < other.error {
    1
  } else if self.u > other.u {
    -1
  } else if self.u < other.u {
    1
  } else if self.v > other.v {
    -1
  } else if self.v < other.v {
    1
  } else {
    0
  }
}

fn validate_collapse(
  mesh : PMMesh,
  vs : Int,
  vt : Int,
  new_pos : Vec3,
) -> (Int, Int) raise CollapseError {
  // 1. Find the two faces sharing edge (vs, vt)
  let shared : Array[Int] = Array(capacity=4)
  let inc_s = mesh.verts[vs].incident_faces
  for i = 0; i < inc_s.length(); i = i + 1 {
    let fid = inc_s[i]
    let f = mesh.faces[fid]
    if f.alive && f.has_vertex(vt) {
      shared.push(fid)
    }
  }
  if shared.length() != 2 {
    raise LinkConditionViolation
  }
  let fl_id = shared[0]
  let fr_id = shared[1]
  let opp_l = mesh.faces[fl_id].other_vertex(vs, vt)
  let opp_r = mesh.faces[fr_id].other_vertex(vs, vt)
  if opp_l == opp_r {
    raise LinkConditionViolation
  }

  // 2. Verify exact Link Condition: N(vs) \cap N(vt) == {opp_l, opp_r}
  let ns = mesh.collect_neighbors(vs)
  let nt = mesh.collect_neighbors(vt)
  let mut common = 0
  for i = 0; i < ns.length(); i = i + 1 {
    let w = ns[i]
    let mut in_t = false
    for j = 0; j < nt.length(); j = j + 1 {
      if nt[j] == w {
        in_t = true
        break
      }
    }
    if in_t {
      if w != opp_l && w != opp_r {
        raise LinkConditionViolation
      }
      common += 1
    }
  }
  if common != 2 {
    raise LinkConditionViolation
  }

  // 3. Prevent creating degree-2 vertices on opp_l or opp_r
  if mesh.collect_neighbors(opp_l).length() <= 3 ||
    mesh.collect_neighbors(opp_r).length() <= 3 {
    raise DegenerateValence
  }

  // 4. Normal foldover & area check across all surviving faces around vs and vt
  let check_lists = [mesh.verts[vs].incident_faces, mesh.verts[vt].incident_faces]
  for li = 0; li < 2; li = li + 1 {
    let lst = check_lists[li]
    for i = 0; i < lst.length(); i = i + 1 {
      let fid = lst[i]
      if fid == fl_id || fid == fr_id {
        continue
      }
      let f = mesh.faces[fid]
      if !f.alive {
        continue
      }
      let old_n = f.normal(mesh)
      let old_len = old_n.norm()
      let p0 = if f.v0 == vs || f.v0 == vt { new_pos } else { mesh.verts[f.v0].pos }
      let p1 = if f.v1 == vs || f.v1 == vt { new_pos } else { mesh.verts[f.v1].pos }
      let p2 = if f.v2 == vs || f.v2 == vt { new_pos } else { mesh.verts[f.v2].pos }
      let new_n = p1.sub(p0).cross(p2.sub(p0))
      let new_len = new_n.norm()
      if new_len < 1.0e-11 || old_len < 1.0e-11 {
        raise TriangleFoldover
      }
      if old_n.dot(new_n) <= 0.1 * old_len * new_len {
        raise TriangleFoldover
      }
    }
  }

  (fl_id, fr_id)
}

fn push_edge_candidate(
  mesh : PMMesh,
  u : Int,
  v : Int,
  pq : @priority_queue.PriorityQueue[CollapseCandidate],
) -> Unit {
  let a = if u < v { u } else { v }
  let b = if u < v { v } else { u }
  let va = mesh.verts[a]
  let vb = mesh.verts[b]
  if !va.alive || !vb.alive {
    return
  }
  let q_sum = va.quadric.add(vb.quadric)
  let (opt_pos, err) = q_sum.optimal_point(va.pos, vb.pos)
  pq.push({
    error: err,
    u: a,
    v: b,
    ver_u: va.version,
    ver_v: vb.version,
    opt_pos,
  })
}

pub struct ProgressiveMesh {
  mesh : PMMesh
  vsplits : Array[VSplitRecord]
  rejected_link : Ref[Int]
  rejected_fold : Ref[Int]
}

pub fn build_progressive_mesh(
  mesh : PMMesh,
  target_faces : Int,
) -> ProgressiveMesh {
  let pq : @priority_queue.PriorityQueue[CollapseCandidate] = @priority_queue.PriorityQueue(
    [],
  )
  for fi = 0; fi < mesh.faces.length(); fi = fi + 1 {
    let f = mesh.faces[fi]
    if f.v0 < f.v1 {
      push_edge_candidate(mesh, f.v0, f.v1, pq)
    }
    if f.v1 < f.v2 {
      push_edge_candidate(mesh, f.v1, f.v2, pq)
    }
    if f.v2 < f.v0 {
      push_edge_candidate(mesh, f.v2, f.v0, pq)
    }
  }

  let vsplits : Array[VSplitRecord] = Array(
    capacity=mesh.alive_faces / 2 + 16,
  )
  let rejected_link : Ref[Int] = { val: 0 }
  let rejected_fold : Ref[Int] = { val: 0 }

  while mesh.alive_faces > target_faces && !pq.is_empty() {
    let cand = pq.pop().unwrap()
    let vu = mesh.verts[cand.u]
    let vv = mesh.verts[cand.v]
    if !vu.alive || !vv.alive {
      continue
    }
    if vu.version != cand.ver_u || vv.version != cand.ver_v {
      continue
    }

    // Collapse vv (removed_v) -> vu (kept_v)
    let vs = cand.v
    let vt = cand.u
    let validated = try {
      Some(validate_collapse(mesh, vs, vt, cand.opt_pos))
    } catch {
      LinkConditionViolation => {
        rejected_link.val += 1
        None
      }
      TriangleFoldover => {
        rejected_fold.val += 1
        None
      }
      DegenerateValence => None
    }
    let (fl_id, fr_id) = match validated {
      Some(pair) => pair
      None => continue
    }

    let fl = mesh.faces[fl_id]
    let fr = mesh.faces[fr_id]
    let fl_verts = (fl.v0, fl.v1, fl.v2)
    let fr_verts = (fr.v0, fr.v1, fr.v2)
    let old_pos_s = mesh.verts[vs].pos
    let old_pos_t = mesh.verts[vt].pos

    fl.alive = false
    fr.alive = false
    mesh.verts[vs].alive = false
    mesh.alive_faces -= 2
    mesh.alive_verts -= 1

    mesh.verts[vt].pos = cand.opt_pos
    mesh.verts[vt].quadric = mesh.verts[vt].quadric.add(mesh.verts[vs].quadric)
    mesh.verts[vt].version += 1

    let reassigned : Array[Int] = Array(capacity=8)
    let inc_s = mesh.verts[vs].incident_faces
    for i = 0; i < inc_s.length(); i = i + 1 {
      let fid = inc_s[i]
      if fid == fl_id || fid == fr_id {
        continue
      }
      let f = mesh.faces[fid]
      if !f.alive {
        continue
      }
      f.replace_vertex(vs, vt)
      reassigned.push(fid)
      mesh.verts[vt].incident_faces.push(fid)
    }

    // Prune dead faces from vt.incident_faces to keep fan compact
    let compact : Array[Int] = Array(capacity=mesh.verts[vt].incident_faces.length())
    for i = 0; i < mesh.verts[vt].incident_faces.length(); i = i + 1 {
      let fid = mesh.verts[vt].incident_faces[i]
      if mesh.faces[fid].alive {
        compact.push(fid)
      }
    }
    mesh.verts[vt].incident_faces.clear()
    for i = 0; i < compact.length(); i = i + 1 {
      mesh.verts[vt].incident_faces.push(compact[i])
    }

    vsplits.push({
      kept_v: vt,
      removed_v: vs,
      old_pos_s,
      old_pos_t,
      new_pos: cand.opt_pos,
      fl_id,
      fl_verts,
      fr_id,
      fr_verts,
      reassigned_faces: reassigned,
      collapse_error: cand.error,
    })

    // Re-enqueue incident edges of vt
    let nbrs = mesh.collect_neighbors(vt)
    for i = 0; i < nbrs.length(); i = i + 1 {
      push_edge_candidate(mesh, vt, nbrs[i], pq)
    }
  }

  { mesh, vsplits, rejected_link, rejected_fold }
}

pub fn apply_vsplit(mesh : PMMesh, rec : VSplitRecord) -> Unit {
  let vt = rec.kept_v
  let vs = rec.removed_v
  mesh.verts[vt].pos = rec.old_pos_t
  mesh.verts[vs].alive = true
  mesh.verts[vs].pos = rec.old_pos_s
  mesh.alive_verts += 1

  for i = 0; i < rec.reassigned_faces.length(); i = i + 1 {
    let fid = rec.reassigned_faces[i]
    mesh.faces[fid].replace_vertex(vt, vs)
  }

  let (a0, a1, a2) = rec.fl_verts
  mesh.faces[rec.fl_id].v0 = a0
  mesh.faces[rec.fl_id].v1 = a1
  mesh.faces[rec.fl_id].v2 = a2
  mesh.faces[rec.fl_id].alive = true

  let (b0, b1, b2) = rec.fr_verts
  mesh.faces[rec.fr_id].v0 = b0
  mesh.faces[rec.fr_id].v1 = b1
  mesh.faces[rec.fr_id].v2 = b2
  mesh.faces[rec.fr_id].alive = true
  mesh.alive_faces += 2
}
