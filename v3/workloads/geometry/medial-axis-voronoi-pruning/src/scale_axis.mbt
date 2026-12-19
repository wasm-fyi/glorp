pub struct SkeletonSummary {
  raw_nodes : Int
  pruned_nodes : Int
  edges : Int
  leaves : Int
  junctions : Int
  total_length : Double
  mean_radius : Double
  coord_hash : UInt64
}

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn qf(v : Double, s : Double) -> UInt64 {
  (v * s).round().to_int64().reinterpret_as_uint64()
}

/// Miklos-Giesen-John Scale-Axis Transform (SAT) ball containment & topology-preserving pruning:
/// Scales all medial balls by factor `scale_s` and prunes leaf/noise poles whose scaled ball is
/// dominated by a larger neighboring/containing ball, then contracts degree-2/pruned bridges.
pub fn run_scale_axis_pruning(
  nodes : Array[MedialNode],
  scale_s : Double,
  min_radius_ratio : Double,
) -> SkeletonSummary {
  let n = nodes.length()
  let active : Array[Bool] = Array::make(n, true)

  // Compute max medial radius for relative scale threshold
  let mut max_r = 1.0e-9
  for i = 0; i < n; i = i + 1 {
    if nodes[i].radius > max_r {
      max_r = nodes[i].radius
    }
  }

  // 1. Scale-axis ball dominance test:
  // A ball B(c_i, s*r_i) is covered by B(c_j, s*r_j) if dist(c_i, c_j) + s*r_i <= s*r_j.
  // Also prune tiny peripheral noise balls below min_radius_ratio * max_r unless they bridge two larger components.
  for i = 0; i < n; i = i + 1 {
    let ni = nodes[i]
    let si = scale_s * ni.radius
    for j = 0; j < n; j = j + 1 {
      if i == j {
        continue
      }
      let nj = nodes[j]
      if nj.radius <= ni.radius {
        continue
      }
      let sj = scale_s * nj.radius
      let dist = ni.pos.dist(nj.pos)
      if dist + si <= sj * 1.02 {
        active[i] = false
        break
      }
    }
  }

  // 2. Iterative leaf peeling on noise-spike Voronoi branches under SAT & angle threshold
  let mut changed = true
  while changed {
    changed = false
    for i = 0; i < n; i = i + 1 {
      if !active[i] {
        continue
      }
      let ni = nodes[i]
      let mut alive_deg = 0
      let mut best_nbr : MedialNode? = None
      for k = 0; k < ni.neighbors.length(); k = k + 1 {
        let nb = ni.neighbors[k]
        if active[nb.id] {
          alive_deg = alive_deg + 1
          best_nbr = Some(nb)
        }
      }
      if alive_deg == 1 {
        match best_nbr {
          None => ()
          Some(nb) => {
            let d = ni.pos.dist(nb.pos)
            let covered_by_scaled_nbr = d + scale_s * ni.radius <=
              scale_s * nb.radius * 1.08
            let tiny_spike = ni.radius < min_radius_ratio * max_r &&
              ni.angle_score < 4.5
            if covered_by_scaled_nbr || tiny_spike {
              active[i] = false
              changed = true
            }
          }
        }
      }
    }
  }

  let mut pruned_nodes = 0
  let mut edges = 0
  let mut leaves = 0
  let mut junctions = 0
  let mut total_length = 0.0
  let mut radius_sum = 0.0
  let mut coord_hash = 0xcbf29ce484222325UL

  for i = 0; i < n; i = i + 1 {
    if !active[i] {
      continue
    }
    let ni = nodes[i]
    pruned_nodes = pruned_nodes + 1
    radius_sum = radius_sum + ni.radius
    coord_hash = mix64(coord_hash, qf(ni.pos.x, 1.0e4))
    coord_hash = mix64(coord_hash, qf(ni.pos.y, 1.0e4))
    coord_hash = mix64(coord_hash, qf(ni.pos.z, 1.0e4))
    coord_hash = mix64(coord_hash, qf(ni.radius, 1.0e4))

    let mut deg = 0
    for k = 0; k < ni.neighbors.length(); k = k + 1 {
      let nb = ni.neighbors[k]
      if active[nb.id] {
        deg = deg + 1
        if ni.id < nb.id {
          edges = edges + 1
          total_length = total_length + ni.pos.dist(nb.pos)
        }
      }
    }
    if deg <= 1 {
      leaves = leaves + 1
    } else if deg >= 3 {
      junctions = junctions + 1
    }
  }

  let mean_radius = if pruned_nodes > 0 {
    radius_sum / pruned_nodes.to_double()
  } else {
    0.0
  }

  {
    raw_nodes: n,
    pruned_nodes,
    edges,
    leaves,
    junctions,
    total_length,
    mean_radius,
    coord_hash,
  }
}
