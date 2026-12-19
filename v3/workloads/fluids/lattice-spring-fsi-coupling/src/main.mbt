fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn quant_u64(v : Double, scale : Double) -> UInt64 {
  let s = clamp_d(v * scale, -1.0e9, 1.0e9)
  s.to_int64().reinterpret_as_uint64()
}

pub fn benchmark() -> UInt64 {
  let nx = 56
  let ny = 40
  let h = 0.015
  let grid = FluidGrid::new(nx, ny, h)
  let upper_valve = build_heart_valve_leaflet(true, nx, ny, h)
  let lower_valve = build_heart_valve_leaflet(false, nx, ny, h)
  let fish = build_swimming_fish(nx, ny, h)
  let bodies = [upper_valve, lower_valve, fish]

  let dt = 0.004
  let mut total_elastic = 0.0
  for step = 0; step < 20; step = step + 1 {
    let t = step.to_double() * dt
    clear_fluid_forces(grid)
    for b = 0; b < bodies.length(); b = b + 1 {
      total_elastic = total_elastic + evaluate_structural_forces(bodies[b], t)
      spread_forces(grid, bodies[b])
    }
    step_fluid_navier_stokes(grid, dt, t)
    for b = 0; b < bodies.length(); b = b + 1 {
      interpolate_and_advect(grid, bodies[b], dt)
    }
  }

  let tip_upper = upper_valve.nodes[upper_valve.nodes.length() - 1]
  let tip_lower = lower_valve.nodes[lower_valve.nodes.length() - 1]
  let orifice_gap = tip_upper.y - tip_lower.y
  let fish_tail = fish.nodes[fish.nodes.length() - 1]

  let mut hash = 14695981039346656037UL
  hash = fnv_mix(hash, quant_u64(total_elastic, 10000.0))
  hash = fnv_mix(hash, quant_u64(orifice_gap, 100000.0))
  hash = fnv_mix(hash, quant_u64(fish_tail.y, 100000.0))
  hash = fnv_mix(hash, quant_u64(fish_tail.vx, 10000.0))

  for b = 0; b < bodies.length(); b = b + 1 {
    let nodes = bodies[b].nodes
    for k = 0; k < nodes.length(); k = k + 1 {
      hash = fnv_mix(hash, quant_u64(nodes[k].x, 100000.0))
      hash = fnv_mix(hash, quant_u64(nodes[k].y, 100000.0))
    }
  }

  let n = nx * ny
  for i = 0; i < n; i = i + 7 {
    hash = fnv_mix(hash, quant_u64(grid.u[i], 10000.0))
    hash = fnv_mix(hash, quant_u64(grid.v[i], 10000.0))
    hash = fnv_mix(hash, quant_u64(grid.p[i], 10000.0))
  }
  hash
}
