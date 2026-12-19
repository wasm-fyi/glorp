// Manifold Euler Operators: MVFS/polyhedron, MEF, KEF, MEV, KEV, EdgeSplit, EdgeFlip, HandleBridge

fn link_he(a : HalfEdge, b : HalfEdge) -> Unit {
  a.next = Some(b)
  b.prev = Some(a)
}

fn pair_twins(a : HalfEdge, b : HalfEdge) -> Unit {
  a.twin = Some(b)
  b.twin = Some(a)
}

pub fn build_from_polys(
  positions : Array[Vec3],
  polys : Array[Array[Int]],
) -> HEMesh {
  let mesh = HEMesh::new()
  let verts : Array[HEVertex] = Array(capacity=positions.length())
  for i = 0; i < positions.length(); i = i + 1 {
    verts.push(mesh.alloc_vertex(positions[i]))
  }
  let map : @hashmap.HashMap[UInt64, HalfEdge] = @hashmap.HashMap(
    [],
    capacity=polys.length() * 4,
  )
  for fi = 0; fi < polys.length(); fi = fi + 1 {
    let poly = polys[fi]
    let f = mesh.alloc_face()
    let hes : Array[HalfEdge] = Array(capacity=poly.length())
    for k = 0; k < poly.length(); k = k + 1 {
      let u = poly[k]
      let v = poly[(k + 1) % poly.length()]
      let he = mesh.alloc_edge(verts[u], f)
      if verts[u].edge is None {
        verts[u].edge = Some(he)
      }
      hes.push(he)
      let key = (u.to_uint64() << 32) | (v.to_uint64() & 0xFFFFFFFFUL)
      map.set(key, he)
    }
    for k = 0; k < poly.length(); k = k + 1 {
      link_he(hes[k], hes[(k + 1) % poly.length()])
    }
    f.edge = Some(hes[0])
  }
  for i = 0; i < mesh.edges.length(); i = i + 1 {
    let e = mesh.edges[i]
    let u = e.vert.id
    let v = e.next.unwrap().vert.id
    let rev = (v.to_uint64() << 32) | (u.to_uint64() & 0xFFFFFFFFUL)
    match map.get(rev) {
      Some(tw) => e.twin = Some(tw)
      None => ()
    }
  }
  mesh
}

// MEF: Make Edge and Face splitting face containing h1 and h2 (both outgoing from vertices to connect)
pub fn euler_mef(mesh : HEMesh, h1 : HalfEdge, h2 : HalfEdge) -> HalfEdge? {
  if !h1.alive || !h2.alive || h1.face.id != h2.face.id {
    return None
  }
  if h1.vert.id == h2.vert.id ||
    h1.next.unwrap().id == h2.id ||
    h2.next.unwrap().id == h1.id {
    return None
  }
  let f_old = h1.face
  let f_new = mesh.alloc_face()
  let e_new = mesh.alloc_edge(h1.vert, f_old)
  let e_tw = mesh.alloc_edge(h2.vert, f_new)
  pair_twins(e_new, e_tw)

  let h1_prev = h1.prev.unwrap()
  let h2_prev = h2.prev.unwrap()

  // Loop for f_old: h2 -> ... -> h1_prev -> e_new -> h2
  link_he(h1_prev, e_new)
  link_he(e_new, h2)
  f_old.edge = Some(e_new)

  // Loop for f_new: h1 -> ... -> h2_prev -> e_tw -> h1
  link_he(h2_prev, e_tw)
  link_he(e_tw, h1)
  f_new.edge = Some(e_tw)

  // Reassign face pointer along f_new's loop
  let mut cur = h1
  while true {
    cur.face = f_new
    cur = cur.next.unwrap()
    if cur.id == h1.id {
      break
    }
  }

  Some(e_new)
}

// KEF: Kill Edge and Face (inverse of MEF): removes edge e and merges e.twin.face into e.face
pub fn euler_kef(e : HalfEdge) -> Bool {
  if !e.alive {
    return false
  }
  let tw = e.twin.unwrap()
  let f_keep = e.face
  let f_drop = tw.face
  if f_keep.id == f_drop.id {
    return false
  }

  let e_prev = e.prev.unwrap()
  let e_next = e.next.unwrap()
  let tw_prev = tw.prev.unwrap()
  let tw_next = tw.next.unwrap()

  // Fix vertex outgoing edges if they pointed to e or tw
  if e.vert.edge.unwrap().id == e.id {
    e.vert.edge = Some(tw_next)
  }
  if tw.vert.edge.unwrap().id == tw.id {
    tw.vert.edge = Some(e_next)
  }

  // Splice loops
  link_he(e_prev, tw_next)
  link_he(tw_prev, e_next)

  f_keep.edge = Some(e_next)
  f_drop.alive = false
  e.alive = false
  tw.alive = false

  let mut cur = tw_next
  while true {
    cur.face = f_keep
    cur = cur.next.unwrap()
    if cur.id == tw_next.id {
      break
    }
  }
  true
}

// MEV: Split vertex v = h1.vert into v and v_new along wedge [h1, h2) around v
// h1 and h2 are two distinct outgoing half-edges of v
pub fn euler_mev(
  mesh : HEMesh,
  h1 : HalfEdge,
  h2 : HalfEdge,
  pos_new : Vec3,
) -> (HEVertex, HalfEdge)? {
  if !h1.alive || !h2.alive || h1.id == h2.id || h1.vert.id != h2.vert.id {
    return None
  }
  let v_old = h1.vert
  let v_new = mesh.alloc_vertex(pos_new)

  // Move outgoing half-edges from h1 (inclusive) CCW around v_old up to h2 (exclusive) onto v_new
  let mut cur = h1
  let mut steps = 0
  while cur.id != h2.id {
    cur.vert = v_new
    cur = cur.prev.unwrap().twin.unwrap()
    steps += 1
    if steps > 128 {
      return None
    }
  }
  v_new.edge = Some(h1)
  v_old.edge = Some(h2)

  // Gap 1 (CCW end, before h2): in h2.twin.face, between h2.twin (ends at v_old) and h2.twin.next (starts at v_new)
  // Gap 2 (CW end, before h1): in h1.twin.face, between h1.twin (ends at v_new) and h1.twin.next (starts at v_old)
  let h2_tw = h2.twin.unwrap()
  let h2_tw_nxt = h2_tw.next.unwrap()
  let h1_tw = h1.twin.unwrap()
  let h1_tw_nxt = h1_tw.next.unwrap()

  let e_a = mesh.alloc_edge(v_old, h2_tw.face)
  let e_b = mesh.alloc_edge(v_new, h1_tw.face)
  pair_twins(e_a, e_b)

  link_he(h2_tw, e_a)
  link_he(e_a, h2_tw_nxt)
  link_he(h1_tw, e_b)
  link_he(e_b, h1_tw_nxt)

  Some((v_new, e_a))
}

// KEV: Kill Edge and Vertex (inverse of MEV): contracts e (v_old -> v_new) when e.face != e.twin.face
// Merges e.twin.vert into e.vert
pub fn euler_kev(e : HalfEdge) -> Bool {
  if !e.alive {
    return false
  }
  let tw = e.twin.unwrap()
  if e.face.id == tw.face.id {
    return false
  }
  if e.face.degree() <= 3 || tw.face.degree() <= 3 {
    return false
  }
  let v_keep = e.vert
  let v_drop = tw.vert
  if v_keep.id == v_drop.id {
    return false
  }

  // Reassign all outgoing half-edges of v_drop to v_keep
  let mut cur = tw.prev.unwrap().twin.unwrap()
  let mut steps = 0
  while cur.id != tw.id {
    cur.vert = v_keep
    cur = cur.prev.unwrap().twin.unwrap()
    steps += 1
    if steps > 128 {
      return false
    }
  }

  let e_prev = e.prev.unwrap()
  let e_next = e.next.unwrap()
  let tw_prev = tw.prev.unwrap()
  let tw_next = tw.next.unwrap()

  link_he(e_prev, e_next)
  link_he(tw_prev, tw_next)

  e.face.edge = Some(e_next)
  tw.face.edge = Some(tw_next)
  v_keep.edge = Some(tw_next)
  v_drop.alive = false
  e.alive = false
  tw.alive = false
  true
}

// Triangle Edge Flip (preserves V, E, F)
pub fn euler_edge_flip(e : HalfEdge) -> Bool {
  if !e.alive {
    return false
  }
  let tw = e.twin.unwrap()
  let f0 = e.face
  let f1 = tw.face
  if f0.id == f1.id || f0.degree() != 3 || f1.degree() != 3 {
    return false
  }
  let v0 = e.vert
  let v1 = tw.vert
  if v0.valence() <= 3 || v1.valence() <= 3 {
    return false
  }
  let e_next = e.next.unwrap()
  let e_prev = e.prev.unwrap()
  let tw_next = tw.next.unwrap()
  let tw_prev = tw.prev.unwrap()

  let v_opp0 = e_prev.vert
  let v_opp1 = tw_prev.vert
  if v_opp0.id == v_opp1.id {
    return false
  }

  // Ensure v0 and v1 do not point to e / tw
  if v0.edge.unwrap().id == e.id {
    v0.edge = Some(tw_next)
  }
  if v1.edge.unwrap().id == tw.id {
    v1.edge = Some(e_next)
  }

  e.vert = v_opp1
  tw.vert = v_opp0

  link_he(e, e_prev)
  link_he(e_prev, tw_next)
  link_he(tw_next, e)
  tw_next.face = f0

  link_he(tw, tw_prev)
  link_he(tw_prev, e_next)
  link_he(e_next, tw)
  e_next.face = f1

  f0.edge = Some(e)
  f1.edge = Some(tw)
  true
}

// Triangle Edge Collapse (inverse of edge split): collapses edge e (v0 -> v1) keeping v1
// Verifies manifold link condition (exactly 2 shared neighbors) and opp valences >= 4
pub fn euler_edge_collapse(e : HalfEdge) -> Bool {
  if !e.alive {
    return false
  }
  let tw = e.twin.unwrap()
  let f0 = e.face
  let f1 = tw.face
  if f0.id == f1.id || f0.degree() != 3 || f1.degree() != 3 {
    return false
  }
  let v_drop = e.vert
  let v_keep = tw.vert
  if v_drop.id == v_keep.id {
    return false
  }

  let e_next = e.next.unwrap()
  let e_prev = e.prev.unwrap()
  let tw_next = tw.next.unwrap()
  let tw_prev = tw.prev.unwrap()
  let v_opp0 = e_prev.vert
  let v_opp1 = tw_prev.vert
  if v_opp0.id == v_opp1.id {
    return false
  }
  if v_opp0.valence() < 4 || v_opp1.valence() < 4 {
    return false
  }

  // Link condition: N(v_drop) \cap N(v_keep) == {v_opp0, v_opp1}
  let nd : Array[Int] = Array()
  let mut cur = v_drop.edge.unwrap()
  for _s = 0; _s < 64; _s = _s + 1 {
    nd.push(cur.next.unwrap().vert.id)
    cur = cur.prev.unwrap().twin.unwrap()
    if cur.id == v_drop.edge.unwrap().id {
      break
    }
  }
  let mut shared_cnt = 0
  let mut cur_k = v_keep.edge.unwrap()
  for _s = 0; _s < 64; _s = _s + 1 {
    let w = cur_k.next.unwrap().vert.id
    for i = 0; i < nd.length(); i = i + 1 {
      if nd[i] == w {
        if w != v_opp0.id && w != v_opp1.id {
          return false
        }
        shared_cnt += 1
      }
    }
    cur_k = cur_k.prev.unwrap().twin.unwrap()
    if cur_k.id == v_keep.edge.unwrap().id {
      break
    }
  }
  if shared_cnt != 2 {
    return false
  }

  // Reassign all outgoing half-edges of v_drop (except e) to v_keep
  let mut c = v_drop.edge.unwrap()
  let start_c = c
  for _s = 0; _s < 64; _s = _s + 1 {
    let nxt_around = c.prev.unwrap().twin.unwrap()
    if c.id != e.id {
      c.vert = v_keep
    }
    c = nxt_around
    if c.id == start_c.id {
      break
    }
  }

  // Merge pairs across f0 (e_next <-> e_prev) and f1 (tw_next <-> tw_prev)
  let a_out = e_next.twin.unwrap() // v_opp0 -> v_keep
  let a_in = e_prev.twin.unwrap()  // v_drop -> v_opp0 (now v_keep -> v_opp0)
  pair_twins(a_out, a_in)

  let b_out = tw_next.twin.unwrap() // v_opp1 -> v_keep
  let b_in = tw_prev.twin.unwrap()  // v_keep -> v_opp1
  pair_twins(b_out, b_in)

  v_keep.pos = v_keep.pos.add(v_drop.pos).scale(0.5)
  v_keep.edge = Some(a_in)
  v_opp0.edge = Some(a_out)
  v_opp1.edge = Some(b_out)

  f0.alive = false
  f1.alive = false
  v_drop.alive = false
  e.alive = false
  tw.alive = false
  e_next.alive = false
  e_prev.alive = false
  tw_next.alive = false
  tw_prev.alive = false
  true
}

// Triangle Edge Split: splits edge e at midpoint and triangulates both incident triangles
pub fn euler_edge_split(mesh : HEMesh, e : HalfEdge) -> HEVertex? {
  if !e.alive {
    return None
  }
  let tw = e.twin.unwrap()
  let f0 = e.face
  let f1 = tw.face
  if f0.id == f1.id || f0.degree() != 3 || f1.degree() != 3 {
    return None
  }

  let v0 = e.vert
  let v1 = tw.vert
  let e_next = e.next.unwrap()
  let e_prev = e.prev.unwrap()
  let tw_next = tw.next.unwrap()
  let tw_prev = tw.prev.unwrap()
  let v_opp0 = e_prev.vert
  let v_opp1 = tw_prev.vert

  let mid_pos = v0.pos.add(v1.pos).scale(0.5)
  let vm = mesh.alloc_vertex(mid_pos)

  // Split edge e into (v0->vm) [reuse e] and (vm->v1) [new e_top],
  // with twins (vm->v0) [reuse tw] and (v1->vm) [new tw_top]
  let f2 = mesh.alloc_face()
  let f3 = mesh.alloc_face()

  let e_top = mesh.alloc_edge(vm, f2)
  let tw_top = mesh.alloc_edge(v1, f3)
  pair_twins(e_top, tw_top)

  // Spoke edges: vm <-> v_opp0 (s0_up, s0_dn), vm <-> v_opp1 (s1_up, s1_dn)
  let s0_up = mesh.alloc_edge(vm, f0)
  let s0_dn = mesh.alloc_edge(v_opp0, f2)
  pair_twins(s0_up, s0_dn)

  let s1_up = mesh.alloc_edge(vm, f3)
  let s1_dn = mesh.alloc_edge(v_opp1, f1)
  pair_twins(s1_up, s1_dn)

  // Update tw's origin to vm (since tw now goes vm -> v0)
  tw.vert = vm
  if v1.edge.unwrap().id == tw.id {
    v1.edge = Some(tw_top)
  }
  vm.edge = Some(e_top)

  // f0: e (v0->vm) -> s0_up (vm->v_opp0) -> e_prev (v_opp0->v0)
  link_he(e, s0_up)
  link_he(s0_up, e_prev)
  link_he(e_prev, e)
  f0.edge = Some(e)

  // f2: e_top (vm->v1) -> e_next (v1->v_opp0) -> s0_dn (v_opp0->vm)
  e_next.face = f2
  link_he(e_top, e_next)
  link_he(e_next, s0_dn)
  link_he(s0_dn, e_top)
  f2.edge = Some(e_top)

  // f3: tw_top (v1->vm) -> s1_up (vm->v_opp1) -> tw_prev (v_opp1->v1)
  tw_prev.face = f3
  link_he(tw_top, s1_up)
  link_he(s1_up, tw_prev)
  link_he(tw_prev, tw_top)
  f3.edge = Some(tw_top)

  // f1: tw (vm->v0) -> tw_next (v0->v_opp1) -> s1_dn (v_opp1->vm)
  link_he(tw, tw_next)
  link_he(tw_next, s1_dn)
  link_he(s1_dn, tw)
  f1.edge = Some(tw)

  Some(vm)
}

// Handle-creation Euler Operator (Kill Two Faces, Make Ring/Tunnel Bridge)
// Increases genus by +1 (Euler characteristic decreases by 2)
// f_a and f_b must be two vertex-disjoint faces of equal degree k >= 3 with outward opposite normals
pub fn euler_bridge_faces(
  mesh : HEMesh,
  h_a_start : HalfEdge,
  h_b_start : HalfEdge,
) -> Bool {
  let f_a = h_a_start.face
  let f_b = h_b_start.face
  if !f_a.alive || !f_b.alive || f_a.id == f_b.id {
    return false
  }
  let deg = f_a.degree()
  if deg != f_b.degree() || deg < 3 {
    return false
  }

  let ring_a : Array[HalfEdge] = Array(capacity=deg)
  let ring_b : Array[HalfEdge] = Array(capacity=deg)
  let mut ca = h_a_start
  let mut cb = h_b_start
  for _i = 0; _i < deg; _i = _i + 1 {
    ring_a.push(ca)
    ring_b.push(cb)
    ca = ca.next.unwrap()
    cb = cb.prev.unwrap() // reverse direction around f_b so normals match tunnel!
  }

  // Verify vertex disjointness
  for i = 0; i < deg; i = i + 1 {
    for j = 0; j < deg; j = j + 1 {
      if ring_a[i].vert.id == ring_b[j].vert.id {
        return false
      }
    }
  }

  // Kill f_a and f_b, reuse ring_a and ring_b (wait: ring_b is walked backward via prev, so its half-edges go v_b_i -> v_b_{i-1},
  // wait: let's look closely! Around f_a, edge k goes a_k -> a_{k+1}.
  // If f_b is opposite, in the tunnel quad (a_k, a_{k+1}, b_{k+1}, b_k)?
  // Wait: if ring_a[k] = a_k -> a_{k+1}, its twin (surviving in the rest of the mesh) goes a_{k+1} -> a_k.
  // So the bridge quad MUST use ring_a[k] in direction a_k -> a_{k+1} (same as ring_a[k]!).
  // On the f_b side, if f_b faces outward away from f_a, then traversing f_b's boundary in the opposite orientation
  // means the edge in the bridge quad must go b_{k+1} -> b_k, which is the SAME direction as the half-edge in f_b
  // when we walk f_b backward! Wait: in f_b, edge cb goes cb.vert -> cb.next.vert. Walking backward with cb = cb.prev,
  // cb's direction is b_{k+1} -> b_k! YES! So ring_b[k] ALSO keeps its exact direction!)
  f_a.alive = false
  f_b.alive = false

  let bridge_faces : Array[HEFace] = Array(capacity=deg)
  let up_edges : Array[HalfEdge] = Array(capacity=deg)
  let dn_edges : Array[HalfEdge] = Array(capacity=deg)

  for k = 0; k < deg; k = k + 1 {
    let bf = mesh.alloc_face()
    bridge_faces.push(bf)
    let a0 = ring_a[k].vert
    let b0 = ring_b[k].next.unwrap().vert
    // up_edges[k]: a_{k+1} -> b_{k+1}, wait: let's define strut[k]: b_k -> a_k and strut_twin[k]: a_k -> b_k!
    let e_up = mesh.alloc_edge(b0, bf) // b_k -> a_k
    let e_dn = mesh.alloc_edge(a0, bf) // a_k -> b_k (belongs to quad k-1)
    pair_twins(e_up, e_dn)
    up_edges.push(e_up)
    dn_edges.push(e_dn)
  }

  for k = 0; k < deg; k = k + 1 {
    let nk = (k + 1) % deg
    let bf = bridge_faces[k]
    let ea = ring_a[k]       // a_k -> a_{k+1}
    let eb = ring_b[k]       // b_{k+1} -> b_k
    let s_right = dn_edges[nk] // a_{k+1} -> b_{k+1}
    let s_left = up_edges[k]   // b_k -> a_k

    ea.face = bf
    eb.face = bf
    s_right.face = bf
    s_left.face = bf

    link_he(ea, s_right)
    link_he(s_right, eb)
    link_he(eb, s_left)
    link_he(s_left, ea)
    bf.edge = Some(ea)
  }

  true
}
