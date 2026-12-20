fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn quant_u64(v : Double, scale : Double) -> UInt64 {
  let s = clamp_d(v * scale, -1.0e9, 1.0e9)
  s.to_int64().reinterpret_as_uint64()
}

pub fn benchmark() -> UInt64 {
  let grid = MacGrid::new(40, 56, 0.004)
  let parcels : @deque.Deque[Parcel] = @deque.Deque::new()
  let seed = b"glorp-spray-v3-seed-2026-wasm-gc"
  let rng = @random.Rand::chacha8(seed=seed)
  let next_id : Ref[Int] = { val: 1 }
  let stats : SprayStats = {
    evaporated_count: 0,
    breakup_count: 0,
    total_vapor_mass: 0.0,
  }

  let dt = 0.00045
  let mut tree_energy_sum = 0.0
  for step = 0; step < 22; step = step + 1 {
    if step < 16 {
      inject_spray_nozzle(parcels, rng, next_id, step, grid)
    }
    clear_sources(grid)
    step_lagrangian_parcels(parcels, grid, dt, next_id, stats)
    step_eulerian_gas(grid, dt)

    if (step & 3) == 3 {
      let active_list : Array[Parcel] = []
      for i = 0; i < parcels.length(); i = i + 1 {
        let p = parcels[i]
        if p.active {
          active_list.push(p)
        }
      }
      let half_dom = 0.5 * grid.ny.to_double() * grid.dx
      let qtree = build_parcel_quadtree(
        active_list,
        0.5 * grid.nx.to_double() * grid.dx,
        half_dom,
        half_dom,
        0,
      )
      // Typed-function-reference fold computing kinetic energy + D^3 volume moment
      let ke = fold_quadtree(qtree, fn(p) {
        0.5 * p.mass * (p.u * p.u + p.v * p.v)
      })
      let d3_sum = fold_quadtree(qtree, fn(p) {
        p.num_drops * p.diam * p.diam * p.diam
      })
      tree_energy_sum = tree_energy_sum + ke + d3_sum * 1.0e6
    }
  }

  // Final Sauter Mean Diameter D32 and field hash
  let mut sum_d3 = 0.0
  let mut sum_d2 = 0.0
  let mut active_cnt = 0
  for i = 0; i < parcels.length(); i = i + 1 {
    let p = parcels[i]
    if p.active {
      active_cnt = active_cnt + 1
      sum_d3 = sum_d3 + p.num_drops * p.diam * p.diam * p.diam
      sum_d2 = sum_d2 + p.num_drops * p.diam * p.diam
    }
  }
  let d32 = if sum_d2 > 1.0e-12 { sum_d3 / sum_d2 } else { 0.0 }

  let mut h = 14695981039346656037UL
  h = fnv_mix(h, stats.evaporated_count.to_uint64())
  h = fnv_mix(h, stats.breakup_count.to_uint64())
  h = fnv_mix(h, active_cnt.to_uint64())
  h = fnv_mix(h, quant_u64(d32, 1.0e8))
  h = fnv_mix(h, quant_u64(stats.total_vapor_mass, 1.0e9))
  h = fnv_mix(h, quant_u64(tree_energy_sum, 1.0e5))

  let n = grid.nx * grid.ny
  for i = 0; i < n; i = i + 5 {
    h = fnv_mix(h, quant_u64(grid.u[i], 10000.0))
    h = fnv_mix(h, quant_u64(grid.v[i], 10000.0))
    h = fnv_mix(h, quant_u64(grid.t_gas[i], 100.0))
    h = fnv_mix(h, quant_u64(grid.y_vap[i], 100000.0))
  }
  h
}
