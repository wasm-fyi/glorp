/// Extracts 3D interior Voronoi pole graph via Bowyer-Watson 3D Delaunay tetrahedralization
pub fn build_voronoi_medial_3d(
  pts_in : Array[Vec3],
  inside_fn : (Vec3) -> Bool,
) -> Array[MedialNode] {
  let n = pts_in.length()
  let pts : Array[Vec3] = []
  for i = 0; i < n; i = i + 1 {
    pts.push(pts_in[i])
  }
  // Super-tetrahedron vertices
  let s0 = pts.length()
  pts.push(Vec3::new(-40.0, -40.0, -40.0))
  pts.push(Vec3::new(60.0, -40.0, -40.0))
  pts.push(Vec3::new(0.0, 60.0, -40.0))
  pts.push(Vec3::new(0.0, 0.0, 60.0))

  let tets : Array[(Int, Int, Int, Int)] = [(s0, s0 + 1, s0 + 2, s0 + 3)]

  fn face_key(a : Int, b : Int, c : Int) -> UInt64 {
    let mut x = a
    let mut y = b
    let mut z = c
    if x > y { let t = x; x = y; y = t }
    if y > z { let t = y; y = z; z = t }
    if x > y { let t = x; x = y; y = t }
    (x.to_uint64() << 40) | (y.to_uint64() << 20) | z.to_uint64()
  }

  for pi = 0; pi < n; pi = pi + 1 {
    let p = pts[pi]
    let bad : Array[(Int, Int, Int, Int)] = []
    let good : Array[(Int, Int, Int, Int)] = []
    for ti = 0; ti < tets.length(); ti = ti + 1 {
      let (a, b, c, d) = tets[ti]
      if insphere3d(pts[a], pts[b], pts[c], pts[d], p) > 1.0e-10 {
        bad.push((a, b, c, d))
      } else {
        good.push((a, b, c, d))
      }
    }

    let face_counts : @hashmap.HashMap[UInt64, (Int, (Int, Int, Int))] = @hashmap.HashMap([])
    for bi = 0; bi < bad.length(); bi = bi + 1 {
      let (a, b, c, d) = bad[bi]
      let faces = [(a, b, c), (a, b, d), (a, c, d), (b, c, d)]
      for fi = 0; fi < 4; fi = fi + 1 {
        let (u, v, w) = faces[fi]
        let k = face_key(u, v, w)
        match face_counts.get(k) {
          Some((cnt, orig)) => face_counts.set(k, (cnt + 1, orig))
          None => face_counts.set(k, (1, (u, v, w)))
        }
      }
    }

    tets.clear()
    for i = 0; i < good.length(); i = i + 1 {
      tets.push(good[i])
    }
    for _, entry in face_counts {
      let (cnt, (u, v, w)) = entry
      if cnt == 1 {
        if orient3d(pts[u], pts[v], pts[w], p) < 0.0 {
          tets.push((v, u, w, pi))
        } else {
          tets.push((u, v, w, pi))
        }
      }
    }
  }

  let tet_to_node : Array[Int] = Array::make(tets.length(), -1)
  let nodes : Array[MedialNode] = []
  let face_adj : @hashmap.HashMap[UInt64, Array[Int]] = @hashmap.HashMap([])

  for ti = 0; ti < tets.length(); ti = ti + 1 {
    let (a, b, c, d) = tets[ti]
    if a >= s0 || b >= s0 || c >= s0 || d >= s0 {
      continue
    }
    let (cc, r, ok) = circumsphere3d(pts[a], pts[b], pts[c], pts[d])
    if ok && r < 20.0 && inside_fn(cc) {
      let max_edge = pts[a].dist(pts[b])
      let nid = nodes.length()
      tet_to_node[ti] = nid
      nodes.push({
        id: nid,
        pos: cc,
        radius: r,
        angle_score: if r > 1.0e-12 { max_edge / r } else { 0.0 },
        neighbors: [],
        alive: true,
      })
      let faces = [(a, b, c), (a, b, d), (a, c, d), (b, c, d)]
      for fi = 0; fi < 4; fi = fi + 1 {
        let (u, v, w) = faces[fi]
        let k = face_key(u, v, w)
        match face_adj.get(k) {
          Some(arr) => arr.push(ti)
          None => face_adj.set(k, [ti])
        }
      }
    }
  }

  for _, adj in face_adj {
    if adj.length() == 2 {
      let n0 = tet_to_node[adj[0]]
      let n1 = tet_to_node[adj[1]]
      if n0 >= 0 && n1 >= 0 && n0 != n1 {
        nodes[n0].neighbors.push(nodes[n1])
        nodes[n1].neighbors.push(nodes[n0])
      }
    }
  }

  nodes
}
