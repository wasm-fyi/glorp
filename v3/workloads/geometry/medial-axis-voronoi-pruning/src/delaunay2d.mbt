pub struct MedialNode {
  id : Int
  pos : Vec3
  radius : Double
  angle_score : Double
  neighbors : Array[MedialNode]
  alive : Bool
}

/// Extracts 2D interior Voronoi pole graph & dual Delaunay chords via Bowyer-Watson triangulation
pub fn build_voronoi_medial_2d(poly : Array[Vec2]) -> Array[MedialNode] {
  let n = poly.length()
  let mut min_x = 1.0e30
  let mut min_y = 1.0e30
  let mut max_x = -1.0e30
  let mut max_y = -1.0e30
  for i = 0; i < n; i = i + 1 {
    let p = poly[i]
    if p.x < min_x { min_x = p.x }
    if p.y < min_y { min_y = p.y }
    if p.x > max_x { max_x = p.x }
    if p.y > max_y { max_y = p.y }
  }
  let dx = max_x - min_x
  let dy = max_y - min_y
  let dmax = if dx > dy { dx } else { dy }
  let mid_x = 0.5 * (min_x + max_x)
  let mid_y = 0.5 * (min_y + max_y)

  let pts : Array[Vec2] = []
  for i = 0; i < n; i = i + 1 {
    pts.push(poly[i])
  }
  // 3 super-triangle vertices appended at end
  let s0 = pts.length()
  pts.push(Vec2::new(mid_x - 4.0 * dmax, mid_y - 2.0 * dmax))
  pts.push(Vec2::new(mid_x + 4.0 * dmax, mid_y - 2.0 * dmax))
  pts.push(Vec2::new(mid_x, mid_y + 5.0 * dmax))

  let tris : Array[(Int, Int, Int)] = [(s0, s0 + 1, s0 + 2)]

  // Bowyer-Watson incremental insertion
  for pi = 0; pi < n; pi = pi + 1 {
    let p = pts[pi]
    let bad : Array[Int] = []
    let good : Array[(Int, Int, Int)] = []
    for ti = 0; ti < tris.length(); ti = ti + 1 {
      let (a, b, c) = tris[ti]
      let (cc, r) = circumcircle2d(pts[a], pts[b], pts[c])
      if cc.dist(p) <= r + 1.0e-11 {
        bad.push(ti)
      } else {
        good.push((a, b, c))
      }
    }
    let poly_edges : Array[(Int, Int)] = []
    for bi = 0; bi < bad.length(); bi = bi + 1 {
      let (a, b, c) = tris[bad[bi]]
      let edges = [(a, b), (b, c), (c, a)]
      for ei = 0; ei < 3; ei = ei + 1 {
        let (u, v) = edges[ei]
        let mut shared = false
        for bj = 0; bj < bad.length(); bj = bj + 1 {
          if bi == bj {
            continue
          }
          let (x, y, z) = tris[bad[bj]]
          if (u == y && v == x) || (u == z && v == y) || (u == x && v == z) ||
            (u == x && v == y) || (u == y && v == z) || (u == z && v == x) {
            shared = true
            break
          }
        }
        if !shared {
          poly_edges.push((u, v))
        }
      }
    }
    tris.clear()
    for i = 0; i < good.length(); i = i + 1 {
      tris.push(good[i])
    }
    for i = 0; i < poly_edges.length(); i = i + 1 {
      let (u, v) = poly_edges[i]
      if orient2d(pts[u], pts[v], p) < 0.0 {
        tris.push((v, u, pi))
      } else {
        tris.push((u, v, pi))
      }
    }
  }

  // Filter interior Delaunay triangles -> Voronoi pole nodes
  let tri_to_node : Array[Int] = Array::make(tris.length(), -1)
  let nodes : Array[MedialNode] = []
  let edge_to_tris : @hashmap.HashMap[UInt64, Array[Int]] = @hashmap.HashMap([])

  for ti = 0; ti < tris.length(); ti = ti + 1 {
    let (a, b, c) = tris[ti]
    if a >= s0 || b >= s0 || c >= s0 {
      continue
    }
    let (cc, r) = circumcircle2d(pts[a], pts[b], pts[c])
    if point_in_polygon(cc, poly) && r < dmax {
      // Object separation angle score from circumradius vs triangle perimeter
      let perim = pts[a].dist(pts[b]) + pts[b].dist(pts[c]) + pts[c].dist(pts[a])
      let angle_score = if r > 1.0e-12 { perim / r } else { 0.0 }
      let nid = nodes.length()
      tri_to_node[ti] = nid
      nodes.push({
        id: nid,
        pos: Vec3::new(cc.x, cc.y, 0.0),
        radius: r,
        angle_score,
        neighbors: [],
        alive: true,
      })
      let es = [(a, b), (b, c), (c, a)]
      for ei = 0; ei < 3; ei = ei + 1 {
        let (u, v) = es[ei]
        let key = if u < v {
          (u.to_uint64() << 32) | v.to_uint64()
        } else {
          (v.to_uint64() << 32) | u.to_uint64()
        }
        match edge_to_tris.get(key) {
          Some(arr) => arr.push(ti)
          None => edge_to_tris.set(key, [ti])
        }
      }
    }
  }

  // Link dual Delaunay chords between adjacent interior Voronoi poles
  for _, adj in edge_to_tris {
    if adj.length() == 2 {
      let n0 = tri_to_node[adj[0]]
      let n1 = tri_to_node[adj[1]]
      if n0 >= 0 && n1 >= 0 && n0 != n1 {
        nodes[n0].neighbors.push(nodes[n1])
        nodes[n1].neighbors.push(nodes[n0])
      }
    }
  }

  nodes
}
