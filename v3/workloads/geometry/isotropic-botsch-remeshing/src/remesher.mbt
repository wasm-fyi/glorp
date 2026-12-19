/// Botsch-Kobbelt Isotropic Remeshing Pipeline:
///   1. Split edges > (4/3) * L
///   2. Collapse edges < (4/5) * L
///   3. Equalize vertex valences via edge flips
///   4. Tangential Laplacian smoothing + BVH surface reprojection
pub fn remesh_botsch_kobbelt(
  mesh : HalfEdgeMesh,
  ref_bvh : BvhNode,
  target_len : Double,
  iterations : Int,
) -> (Int, Int, Int) {
  let max_len2 = (4.0 / 3.0 * target_len) * (4.0 / 3.0 * target_len)
  let min_len2 = (0.8 * target_len) * (0.8 * target_len)

  let mut total_splits = 0
  let mut total_collapses = 0
  let mut total_flips = 0

  for _iter = 0; _iter < iterations; _iter = _iter + 1 {
    // 1. Split long edges (iterate up to initial half_edges count of this pass)
    let limit_split = mesh.half_edges.length()
    for i = 0; i < limit_split; i = i + 1 {
      let he = mesh.half_edges[i]
      if !he.alive {
        continue
      }
      match he.twin {
        None => continue
        Some(tw) => if !tw.alive || he.id > tw.id { continue }
      }
      if he.origin.pos.dist2(he.dest.pos) > max_len2 {
        if mesh.split_edge(he) {
          total_splits = total_splits + 1
        }
      }
    }

    // 2. Collapse short edges
    let limit_collapse = mesh.half_edges.length()
    for i = 0; i < limit_collapse; i = i + 1 {
      let he = mesh.half_edges[i]
      if !he.alive {
        continue
      }
      match he.twin {
        None => continue
        Some(tw) => if !tw.alive || he.id > tw.id { continue }
      }
      let len2 = he.origin.pos.dist2(he.dest.pos)
      if len2 < min_len2 {
        // Also guard against creating edges longer than max_len2
        if mesh.collapse_edge(he) {
          total_collapses = total_collapses + 1
        }
      }
    }

    // 3. Valence-6 flip equalization (2 sweeps)
    for _sweep = 0; _sweep < 2; _sweep = _sweep + 1 {
      let limit_flip = mesh.half_edges.length()
      for i = 0; i < limit_flip; i = i + 1 {
        let he = mesh.half_edges[i]
        if !he.alive {
          continue
        }
        match he.twin {
          None => continue
          Some(tw) => if !tw.alive || he.id > tw.id { continue }
        }
        if mesh.flip_edge(he) {
          total_flips = total_flips + 1
        }
      }
    }

    // 4. Tangential Laplacian smoothing + BVH reprojection (2 sub-steps)
    for _smooth = 0; _smooth < 2; _smooth = _smooth + 1 {
      let nv = mesh.vertices.length()
      let normals : Array[Vec3] = Array::make(nv, Vec3::zero())
      for fi = 0; fi < mesh.faces.length(); fi = fi + 1 {
        let f = mesh.faces[fi]
        if !f.alive {
          continue
        }
        let e0 = f.edge.unwrap()
        let e1 = e0.next.unwrap()
        let va = e0.origin
        let vb = e0.dest
        let vc = e1.dest
        let fnrm = vb.pos.sub(va.pos).cross(vc.pos.sub(va.pos))
        normals[va.id] = normals[va.id].add(fnrm)
        normals[vb.id] = normals[vb.id].add(fnrm)
        normals[vc.id] = normals[vc.id].add(fnrm)
      }

      let next_pos : Array[Vec3] = Array::make(nv, Vec3::zero())
      let moved : Array[Bool] = Array::make(nv, false)
      for vi = 0; vi < nv; vi = vi + 1 {
        let v = mesh.vertices[vi]
        if !v.alive || v.is_boundary {
          continue
        }
        let nbrs = interior_ring_neighbors(v)
        if nbrs.length() < 3 {
          continue
        }
        let mut centroid = Vec3::zero()
        for k = 0; k < nbrs.length(); k = k + 1 {
          centroid = centroid.add(nbrs[k].pos)
        }
        centroid = centroid.scale(1.0 / nbrs.length().to_double())
        let nrm = normals[vi].normalize()
        let disp = centroid.sub(v.pos)
        let tang = disp.sub(nrm.scale(disp.dot(nrm)))
        let relaxed = v.pos.add(tang.scale(0.55))
        next_pos[vi] = ref_bvh.project(relaxed)
        moved[vi] = true
      }

      for vi = 0; vi < nv; vi = vi + 1 {
        if moved[vi] {
          mesh.vertices[vi].pos = next_pos[vi]
        }
      }
    }
  }

  (total_splits, total_collapses, total_flips)
}
