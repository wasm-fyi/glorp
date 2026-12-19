pub struct ClothVertex {
  mut pos : Vec3
  mut vel : Vec3
  mut force : Vec3
  rest_pos : Vec3
  mut inv_mass : Double
  mut pinned : Bool
}

pub enum EdgeState {
  Intact
  Cohesive
  PreNotch
}

pub struct HalfEdge {
  mut vert : Int       // origin vertex index
  mut twin : Int       // opposite half-edge index (-1 if boundary)
  next : Int           // next half-edge around triangle
  prev : Int           // prev half-edge around triangle
  tri : Int            // owning triangle index
  edge_id : Int        // canonical undirected edge id
}

pub struct ClothEdge {
  he0 : Int
  mut he1 : Int        // -1 if boundary
  mut state : EdgeState
  rest_len : Double
}

pub struct ClothTri {
  mut v0 : Int
  mut v1 : Int
  mut v2 : Int
  he_base : Int        // half-edges are he_base, he_base+1, he_base+2
  // Precomputed rest 2D local basis inverse Dm^-1 (2x2) and rest area
  inv_dm00 : Double
  inv_dm01 : Double
  inv_dm10 : Double
  inv_dm11 : Double
  rest_area : Double
  mut last_stress : Stress2D
  mut world_t1 : Vec3
  mut world_t2 : Vec3
}

pub struct CohesiveElement {
  edge_id : Int
  l0 : Int             // left-flank vertex corresponding to original v0
  l1 : Int             // left-flank vertex corresponding to original v1
  r0 : Int             // right-flank vertex corresponding to original v0
  r1 : Int             // right-flank vertex corresponding to original v1
  rest_len : Double
  mut max_delta : Double
  mut damage : Double
  mut active : Bool
}

pub struct ClothMesh {
  verts : Array[ClothVertex]
  half_edges : Array[HalfEdge]
  edges : Array[ClothEdge]
  tris : Array[ClothTri]
  cohesive_elems : Array[CohesiveElement]
  mut cohesive_inserted : Int
  mut fully_torn : Int
}

fn edge_key(a : Int, b : Int) -> UInt64 {
  let lo = if a < b { a } else { b }
  let hi = if a < b { b } else { a }
  (lo.to_uint64() << 32) | hi.to_uint64()
}

pub fn build_cloth_grid(
  nx : Int,
  ny : Int,
  width : Double,
  height : Double,
  density : Double,
  notch_cols : Int,
) -> ClothMesh {
  let verts : Array[ClothVertex] = []
  let dx = width / nx.to_double()
  let dy = height / ny.to_double()
  let cell_area = dx * dy
  let vert_mass = density * cell_area

  for iy = 0; iy <= ny; iy = iy + 1 {
    for ix = 0; ix <= nx; ix = ix + 1 {
      let x = (ix.to_double() - 0.5 * nx.to_double()) * dx
      let y = (iy.to_double() - 0.5 * ny.to_double()) * dy
      let p = Vec3::new(x, y, 0.0)
      verts.push({
        pos: p,
        vel: Vec3::zero(),
        force: Vec3::zero(),
        rest_pos: p,
        inv_mass: 1.0 / vert_mass,
        pinned: false,
      })
    }
  }

  let stride = nx + 1
  let raw_tris : Array[(Int, Int, Int)] = []
  for iy = 0; iy < ny; iy = iy + 1 {
    for ix = 0; ix < nx; ix = ix + 1 {
      let i00 = iy * stride + ix
      let i10 = iy * stride + ix + 1
      let i01 = (iy + 1) * stride + ix
      let i11 = (iy + 1) * stride + ix + 1
      if ((ix + iy) & 1) == 0 {
        raw_tris.push((i00, i10, i11))
        raw_tris.push((i00, i11, i01))
      } else {
        raw_tris.push((i00, i10, i01))
        raw_tris.push((i10, i11, i01))
      }
    }
  }

  let half_edges : Array[HalfEdge] = []
  let edges : Array[ClothEdge] = []
  let tris : Array[ClothTri] = []
  let edge_map : @hashmap.HashMap[UInt64, Int] = @hashmap.from_array([])

  for ti = 0; ti < raw_tris.length(); ti = ti + 1 {
    let (v0, v1, v2) = raw_tris[ti]
    let p0 = verts[v0].rest_pos
    let p1 = verts[v1].rest_pos
    let p2 = verts[v2].rest_pos
    let e1 = p1.sub(p0)
    let e2 = p2.sub(p0)
    let t1 = e1.normalized()
    let n_rest = e1.cross(e2).normalized()
    let t2 = n_rest.cross(t1).normalized()

    let dm00 = e1.dot(t1)
    let dm10 = e1.dot(t2)
    let dm01 = e2.dot(t1)
    let dm11 = e2.dot(t2)
    let det = dm00 * dm11 - dm01 * dm10
    let inv_det = if det > 1.0e-14 || det < -1.0e-14 { 1.0 / det } else { 1.0 }
    let area = 0.5 * e1.cross(e2).norm()

    let he_base = half_edges.length()
    tris.push({
      v0,
      v1,
      v2,
      he_base,
      inv_dm00: dm11 * inv_det,
      inv_dm01: -dm01 * inv_det,
      inv_dm10: -dm10 * inv_det,
      inv_dm11: dm00 * inv_det,
      rest_area: area,
      last_stress: { sxx: 0.0, syy: 0.0, sxy: 0.0, principal_max: 0.0 },
      world_t1: t1,
      world_t2: t2,
    })

    let vs = [v0, v1, v2]
    for k = 0; k < 3; k = k + 1 {
      let a = vs[k]
      let b = vs[(k + 1) % 3]
      let he_idx = he_base + k
      let next_idx = he_base + (k + 1) % 3
      let prev_idx = he_base + (k + 2) % 3
      let key = edge_key(a, b)
      let eid = match edge_map.get(key) {
        Some(existing_eid) => {
          let e_rec = edges[existing_eid]
          e_rec.he1 = he_idx
          half_edges.push({
            vert: a,
            twin: e_rec.he0,
            next: next_idx,
            prev: prev_idx,
            tri: ti,
            edge_id: existing_eid,
          })
          half_edges[e_rec.he0].twin = he_idx
          existing_eid
        }
        None => {
          let new_eid = edges.length()
          edge_map.set(key, new_eid)
          let rlen = verts[b].rest_pos.sub(verts[a].rest_pos).norm()
          edges.push({
            he0: he_idx,
            he1: -1,
            state: Intact,
            rest_len: rlen,
          })
          half_edges.push({
            vert: a,
            twin: -1,
            next: next_idx,
            prev: prev_idx,
            tri: ti,
            edge_id: new_eid,
          })
          new_eid
        }
      }
      let _ = eid
    }
  }

  let mesh : ClothMesh = {
    verts,
    half_edges,
    edges,
    tris,
    cohesive_elems: [],
    cohesive_inserted: 0,
    fully_torn: 0,
  }

  // Optional pre-notch horizontal slit along midline starting from left edge
  if notch_cols > 0 {
    let mid_row = ny / 2
    for ix = 0; ix < notch_cols; ix = ix + 1 {
      let va = mid_row * stride + ix
      let vb = mid_row * stride + ix + 1
      match edge_map.get(edge_key(va, vb)) {
        Some(eid) => {
          let _ = split_edge_half_edge_seam(mesh, eid, true)
        }
        None => ()
      }
    }
  }

  mesh
}

fn clone_vertex_split(mesh : ClothMesh, v_idx : Int, mass_frac : Double) -> Int {
  let orig = mesh.verts[v_idx]
  orig.inv_mass = orig.inv_mass / (1.0 - mass_frac)
  let new_idx = mesh.verts.length()
  mesh.verts.push({
    pos: orig.pos,
    vel: orig.vel,
    force: Vec3::zero(),
    rest_pos: orig.rest_pos,
    inv_mass: orig.inv_mass * (1.0 - mass_frac) / mass_frac,
    pinned: orig.pinned,
  })
  new_idx
}

fn replace_tri_vertex(mesh : ClothMesh, tri_idx : Int, old_v : Int, new_v : Int) -> Unit {
  let t = mesh.tris[tri_idx]
  if t.v0 == old_v { t.v0 = new_v }
  if t.v1 == old_v { t.v1 = new_v }
  if t.v2 == old_v { t.v2 = new_v }
  for k = 0; k < 3; k = k + 1 {
    let he = mesh.half_edges[t.he_base + k]
    if he.vert == old_v {
      he.vert = new_v
    }
  }
}

/// Inserts a zero-thickness cohesive interface along an interior half-edge pair
/// by cloning seam vertices on the `he1` flank and detaching the half-edge twin link.
pub fn split_edge_half_edge_seam(mesh : ClothMesh, edge_id : Int, is_prenotch : Bool) -> Bool {
  let e = mesh.edges[edge_id]
  match e.state {
    Intact => ()
    _ => return false
  }
  if e.he1 < 0 {
    return false
  }

  let he0 = mesh.half_edges[e.he0]
  let he1 = mesh.half_edges[e.he1]
  let l0 = he0.vert
  let l1 = mesh.half_edges[he0.next].vert

  // Only split interior vertex endpoints if not pinned; duplicate right flank vertices
  let r0 = if mesh.verts[l0].pinned { l0 } else { clone_vertex_split(mesh, l0, 0.45) }
  let r1 = if mesh.verts[l1].pinned { l1 } else { clone_vertex_split(mesh, l1, 0.45) }

  // Walk triangles on the he1 side around l0 and l1? Wait: cleanly reassign he1's triangle
  // and any adjacent triangles sharing l0/l1 on the right side by walking half-edge fans!
  let right_tris : Array[Int] = [he1.tri]
  // Walk fan around l1 starting from he1 -> prev -> twin
  let mut cur = he1.prev
  let mut iter1 = 0
  while iter1 < 16 {
    iter1 = iter1 + 1
    let tw = mesh.half_edges[cur].twin
    if tw < 0 || tw == e.he0 {
      break
    }
    let tw_tri = mesh.half_edges[tw].tri
    if tw_tri == he0.tri {
      break
    }
    right_tris.push(tw_tri)
    cur = mesh.half_edges[tw].prev
  }
  // Walk fan around l0 starting from he1.next -> twin
  let mut cur2 = he1.next
  let mut iter2 = 0
  while iter2 < 16 {
    iter2 = iter2 + 1
    let tw = mesh.half_edges[cur2].twin
    if tw < 0 || tw == e.he0 {
      break
    }
    let tw_tri = mesh.half_edges[tw].tri
    if tw_tri == he0.tri {
      break
    }
    right_tris.push(tw_tri)
    cur2 = mesh.half_edges[tw].next
  }

  for i = 0; i < right_tris.length(); i = i + 1 {
    let tid = right_tris[i]
    if r0 != l0 { replace_tri_vertex(mesh, tid, l0, r0) }
    if r1 != l1 { replace_tri_vertex(mesh, tid, l1, r1) }
  }

  // Detach half-edge twin pointers across the opened cohesive seam
  he0.twin = -1
  he1.twin = -1

  if is_prenotch {
    e.state = PreNotch
  } else {
    e.state = Cohesive
    mesh.cohesive_inserted = mesh.cohesive_inserted + 1
    mesh.cohesive_elems.push({
      edge_id,
      l0,
      l1,
      r0,
      r1,
      rest_len: e.rest_len,
      max_delta: 0.0,
      damage: 0.0,
      active: true,
    })
  }
  true
}
