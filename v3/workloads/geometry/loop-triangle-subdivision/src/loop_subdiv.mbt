let pi_val : Double = 3.14159265358979323846

fn loop_beta(n : Int) -> Double {
  if n <= 3 {
    0.1875 // 3/16
  } else {
    let nf = n.to_double()
    let c = @math.cos(2.0 * pi_val / nf)
    let inner = 0.375 + 0.25 * c
    (0.625 - inner * inner) / nf
  }
}

fn undir_key(u : Int, v : Int) -> UInt64 {
  if u < v {
    (u.to_uint64() << 32) | (v.to_uint64() & 0xffffffffUL)
  } else {
    (v.to_uint64() << 32) | (u.to_uint64() & 0xffffffffUL)
  }
}

/// Performs one full Loop 1-to-4 subdivision step on a closed or open triangle mesh,
/// updating even vertices with Loop/boundary stencils and splitting each face into 4 child triangles.
pub fn subdivide_loop(mesh : HalfEdgeMesh) -> HalfEdgeMesh {
  let nv = mesh.vertices.length()
  let rings = mesh.vertex_rings()

  // Record boundary neighbor pairs for every boundary vertex:
  // outgoing half-edge without twin gives one boundary neighbor (dest);
  // incoming half-edge without twin gives the other boundary neighbor (origin).
  let bnd_next : Array[Int] = Array::make(nv, -1)
  let bnd_prev : Array[Int] = Array::make(nv, -1)
  for i = 0; i < mesh.half_edges.length(); i = i + 1 {
    let he = mesh.half_edges[i]
    if he.twin is None {
      bnd_next[he.origin.id] = he.dest.id
      bnd_prev[he.dest.id] = he.origin.id
    }
  }

  let new_positions : Array[Vec3] = []

  // 1. Even (original) vertex positions
  for vi = 0; vi < nv; vi = vi + 1 {
    let v = mesh.vertices[vi]
    if v.is_boundary {
      let pn = bnd_next[vi]
      let pp = bnd_prev[vi]
      if pn >= 0 && pp >= 0 {
        let p_sum = mesh.vertices[pn].pos.add(mesh.vertices[pp].pos)
        new_positions.push(v.pos.scale(0.75).add(p_sum.scale(0.125)))
      } else {
        new_positions.push(v.pos)
      }
    } else {
      let ring = rings[vi]
      let n = ring.length()
      if n == 0 {
        new_positions.push(v.pos)
      } else {
        let beta = loop_beta(n)
        let mut sum_nbrs = Vec3::zero()
        for k = 0; k < n; k = k + 1 {
          sum_nbrs = sum_nbrs.add(ring[k].dest.pos)
        }
        let self_w = 1.0 - n.to_double() * beta
        new_positions.push(v.pos.scale(self_w).add(sum_nbrs.scale(beta)))
      }
    }
  }

  // 2. Odd (edge midpoint) vertices
  let edge_mid_map : @hashmap.HashMap[UInt64, Int] = @hashmap.HashMap([])
  for i = 0; i < mesh.half_edges.length(); i = i + 1 {
    let he = mesh.half_edges[i]
    let u = he.origin.id
    let v = he.dest.id
    let key = undir_key(u, v)
    if edge_mid_map.get(key) is Some(_) {
      continue
    }
    let pos = match he.twin {
      None => he.origin.pos.add(he.dest.pos).scale(0.5)
      Some(tw) => {
        let w1 = he.next.unwrap().dest.pos
        let w2 = tw.next.unwrap().dest.pos
        he.origin.pos
        .add(he.dest.pos)
        .scale(0.375)
        .add(w1.add(w2).scale(0.125))
      }
    }
    let mid_id = new_positions.length()
    new_positions.push(pos)
    edge_mid_map.set(key, mid_id)
  }

  // 3. 1-to-4 topological split
  let new_tris : Array[(Int, Int, Int)] = []
  for fi = 0; fi < mesh.faces.length(); fi = fi + 1 {
    let f = mesh.faces[fi]
    let e0 = f.edge.unwrap()
    let e1 = e0.next.unwrap()
    let a = e0.origin.id
    let b = e0.dest.id
    let c = e1.dest.id
    let mab = edge_mid_map.get(undir_key(a, b)).unwrap()
    let mbc = edge_mid_map.get(undir_key(b, c)).unwrap()
    let mca = edge_mid_map.get(undir_key(c, a)).unwrap()
    new_tris.push((a, mab, mca))
    new_tris.push((mab, b, mbc))
    new_tris.push((mca, mbc, c))
    new_tris.push((mab, mbc, mca))
  }

  HalfEdgeMesh::from_indexed(new_positions, new_tris)
}

/// Evaluates Loop's exact limit surface positions and limit normals at every vertex.
pub fn evaluate_limit_surface(
  mesh : HalfEdgeMesh,
) -> (Array[Vec3], Array[Vec3]) {
  let nv = mesh.vertices.length()
  let rings = mesh.vertex_rings()

  let bnd_next : Array[Int] = Array::make(nv, -1)
  let bnd_prev : Array[Int] = Array::make(nv, -1)
  for i = 0; i < mesh.half_edges.length(); i = i + 1 {
    let he = mesh.half_edges[i]
    if he.twin is None {
      bnd_next[he.origin.id] = he.dest.id
      bnd_prev[he.dest.id] = he.origin.id
    }
  }

  let limit_pos : Array[Vec3] = []
  let limit_nrm : Array[Vec3] = []

  for vi = 0; vi < nv; vi = vi + 1 {
    let v = mesh.vertices[vi]
    if v.is_boundary {
      let pn = bnd_next[vi]
      let pp = bnd_prev[vi]
      if pn >= 0 && pp >= 0 {
        // Cubic B-spline limit point: (1/6)(p_prev + 4*p + p_next)
        let p_lim = mesh.vertices[pp].pos
          .add(v.pos.scale(4.0))
          .add(mesh.vertices[pn].pos)
          .scale(1.0 / 6.0)
        limit_pos.push(p_lim)
        let t_tan = mesh.vertices[pn].pos.sub(mesh.vertices[pp].pos)
        let ring = rings[vi]
        let mut t_in = Vec3::zero()
        for k = 0; k < ring.length(); k = k + 1 {
          t_in = t_in.add(ring[k].dest.pos.sub(v.pos))
        }
        limit_nrm.push(t_tan.cross(t_in).normalize())
      } else {
        limit_pos.push(v.pos)
        limit_nrm.push(Vec3::new(0.0, 0.0, 1.0))
      }
    } else {
      // Order 1-ring CCW around vertex vi via twin.next
      let ordered : Array[Vec3] = []
      match v.outgoing {
        None => ()
        Some(start_e) => {
          let mut cur = start_e
          let mut steps = 0
          while steps < 32 {
            ordered.push(cur.dest.pos)
            steps = steps + 1
            match cur.prev {
              None => break
              Some(p_e) =>
                match p_e.twin {
                  None => break
                  Some(nxt) => {
                    if nxt.id == start_e.id {
                      break
                    }
                    cur = nxt
                  }
                }
            }
          }
        }
      }
      let n = ordered.length()
      if n < 3 {
        limit_pos.push(v.pos)
        limit_nrm.push(Vec3::new(0.0, 0.0, 1.0))
      } else {
        let beta = loop_beta(n)
        let nf = n.to_double()
        let omega = 3.0 / (8.0 * beta)
        let inv_sum = 1.0 / (omega + nf)
        let mut ring_sum = Vec3::zero()
        let mut t1 = Vec3::zero()
        let mut t2 = Vec3::zero()
        for k = 0; k < n; k = k + 1 {
          let pk = ordered[k]
          ring_sum = ring_sum.add(pk)
          let ang = 2.0 * pi_val * k.to_double() / nf
          t1 = t1.add(pk.scale(@math.cos(ang)))
          t2 = t2.add(pk.scale(@math.sin(ang)))
        }
        limit_pos.push(v.pos.scale(omega).add(ring_sum).scale(inv_sum))
        limit_nrm.push(t1.cross(t2).normalize())
      }
    }
  }
  (limit_pos, limit_nrm)
}
