// Benchmark Entrypoint: Geodesic Long-Range Attachment (LRA) Cloth Tethers

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 31)
}

fn qf(v : Double, scale : Double) -> UInt64 {
  (v * scale).round().to_int64().reinterpret_as_uint64()
}

fn cape_wind(p : Vec3, t : Double, idx : Int) -> Vec3 {
  let gust = 5.5 + 3.2 * @math.sin(t * 2.4 + p.x * 1.3)
  let swirl = 1.8 * @math.cos(t * 3.1 + p.y * 2.1 + idx.to_double() * 0.01)
  Vec3::new(swirl, 0.45 * @math.sin(t * 1.9 + p.z), -gust)
}

fn flag_wind(p : Vec3, t : Double, _idx : Int) -> Vec3 {
  let vortex = @math.sin(t * 5.2 - p.x * 2.6 + p.y * 1.7)
  let flutter = @math.cos(t * 7.1 - p.x * 3.4)
  Vec3::new(14.5 + 2.5 * vortex, 1.4 * flutter, 3.6 * vortex)
}

fn run_cloth_sim(
  mesh : ClothMesh,
  frames : Int,
  dt : Double,
  slack : Double,
  wind_fn : (Vec3, Double, Int) -> Vec3,
  h_in : UInt64
) -> UInt64 {
  try {
    build_geodesic_tree(mesh)
  } catch {
    _ => abort("invalid geodesic tether topology")
  }

  let mut h = mix64(h_in, mesh.topo_order.length().to_uint64())
  for f = 0; f < frames; f = f + 1 {
    let t = f.to_double() * dt
    let st = step_lra_cloth(mesh, dt, t, slack, wind_fn)
    if (f & 3) == 3 || f == frames - 1 {
      h = mix64(h, st.tether_clamps.to_uint64())
      h = mix64(h, qf(st.max_tether_violation_pre, 10000.0))
      h = mix64(h, qf(st.max_tether_violation_post, 10000.0))
      h = mix64(h, qf(st.kinetic_energy, 1000.0))
    }
  }

  for i = 0; i < mesh.n; i = i + 1 {
    let p = mesh.pos[i]
    h = mix64(h, qf(p.x, 10000.0))
    h = mix64(h, qf(p.y, 10000.0))
    h = mix64(h, qf(p.z, 10000.0))
  }
  h
}

pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL

  let cape = build_hero_cape()
  h = run_cloth_sim(cape, 28, 1.0 / 90.0, 0.015, cape_wind, h)

  let flag = build_pennant_flag()
  h = run_cloth_sim(flag, 28, 1.0 / 90.0, 0.01, flag_wind, h)

  h
}
