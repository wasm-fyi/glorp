pub struct LloydStats {
  energies : Array[Double]
  mean_area : Double
  area_stddev : Double
  min_nn_dist : Double
  avg_valence : Double
  total_displacement : Double
}

/// Runs `iters` iterations of Lloyd relaxation on `sites` inside convex `domain`.
pub fn run_lloyd_relaxation(
  sites : Array[Site],
  domain : Array[Vec2],
  iters : Int,
  weighted_density : Bool
) -> LloydStats {
  let n = sites.length()
  let energies : Array[Double] = []
  let mut total_disp = 0.0
  let mut last_areas : Array[Double] = Array::make(n, 0.0)
  let mut last_edges = 0

  for it = 0; it < iters; it = it + 1 {
    let tree = KdTree2D::build(sites)
    let next_x : Array[Double] = Array::make(n, 0.0)
    let next_y : Array[Double] = Array::make(n, 0.0)
    let cur_areas : Array[Double] = Array::make(n, 0.0)
    let mut e_sum = 0.0
    let mut edge_sum = 0

    for i = 0; i < n; i = i + 1 {
      let cell = compute_voronoi_cell(sites, tree, i, domain, weighted_density)
      next_x[i] = cell.cx
      next_y[i] = cell.cy
      cur_areas[i] = cell.area
      e_sum = e_sum + cell.energy
      edge_sum = edge_sum + cell.edge_count
    }

    energies.push(e_sum)
    last_areas = cur_areas
    last_edges = edge_sum

    // Move generators to Voronoi cell centroids (with slight over-relaxation omega=1.15 on early steps)
    let omega = if it < iters / 2 { 1.15 } else { 1.0 }
    for i = 0; i < n; i = i + 1 {
      let dx = next_x[i] - sites[i].x
      let dy = next_y[i] - sites[i].y
      total_disp = total_disp + (dx * dx + dy * dy).sqrt()
      sites[i].x = sites[i].x + omega * dx
      sites[i].y = sites[i].y + omega * dy
    }
  }

  // Final blue-noise spatial uniformity & area variance metrics
  let final_tree = KdTree2D::build(sites)
  let mut min_nn_sq = 1.0e30
  for i = 0; i < n; i = i + 1 {
    let d2 = final_tree.nearest_other_dist_sq(sites, i)
    if d2 < min_nn_sq {
      min_nn_sq = d2
    }
  }

  let mut a_sum = 0.0
  for i = 0; i < n; i = i + 1 {
    a_sum = a_sum + last_areas[i]
  }
  let mean_a = a_sum / n.to_double()
  let mut var_sum = 0.0
  for i = 0; i < n; i = i + 1 {
    let da = last_areas[i] - mean_a
    var_sum = var_sum + da * da
  }

  {
    energies,
    mean_area: mean_a,
    area_stddev: (var_sum / n.to_double()).sqrt(),
    min_nn_dist: min_nn_sq.sqrt(),
    avg_valence: last_edges.to_double() / n.to_double(),
    total_displacement: total_disp,
  }
}
