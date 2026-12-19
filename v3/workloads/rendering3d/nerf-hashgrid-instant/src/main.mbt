fn fnv1a_byte(h : UInt64, b : Byte) -> UInt64 {
  (h ^ b.to_uint64()) * 1099511628211UL
}

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 31)
}

pub fn benchmark() -> UInt64 {
  let rng = Pcg32::new(0x4E45524648415348UL, 0x000000000000BEEFUL)
  let grid = HashGrid::new(rng)
  let mlp = NerfMlp::new(rng)
  let occ = OccupancyGrid::build()

  let (train_loss, train_steps) = train_instant_ngp(grid, mlp, occ, rng)

  let buf = @buffer.Buffer(capacity=36 * 28 * 3 * 2)
  let stats : RenderStats = {
    rays_marched: 0,
    occ_skips: 0,
    network_steps: 0,
    early_terminations: 0,
    exceptions_caught: 0,
  }

  let view_cache : @hashmap.HashMap[Int, Int] = @hashmap.HashMap([], capacity=16)

  render_nerf_view(
    grid,
    mlp,
    occ,
    36,
    28,
    Vec3::new(0.0, 0.85, 2.35),
    Vec3::new(0.0, 0.0, 0.0),
    buf,
    stats,
  )
  view_cache.set(0, stats.network_steps)

  render_nerf_view(
    grid,
    mlp,
    occ,
    36,
    28,
    Vec3::new(1.85, 0.55, 1.55),
    Vec3::new(0.0, -0.05, 0.0),
    buf,
    stats,
  )
  view_cache.set(1, stats.occ_skips)

  let bytes = buf.to_bytes()
  let mut h : UInt64 = 14695981039346656037UL
  for i = 0; i < bytes.length(); i = i + 1 {
    h = fnv1a_byte(h, bytes[i])
  }
  h = fnv1a_u64(h, occ.occupied_cells.to_uint64())
  h = fnv1a_u64(h, train_steps.to_uint64())
  h = fnv1a_u64(h, (train_loss * 1000.0).to_int().to_uint64())
  h = fnv1a_u64(h, grid.lookups.to_uint64())
  h = fnv1a_u64(h, grid.collisions_hashed.to_uint64())
  h = fnv1a_u64(h, mlp.evals.to_uint64())
  h = fnv1a_u64(h, stats.rays_marched.to_uint64())
  h = fnv1a_u64(h, stats.occ_skips.to_uint64())
  h = fnv1a_u64(h, stats.network_steps.to_uint64())
  h = fnv1a_u64(h, stats.early_terminations.to_uint64())
  h = fnv1a_u64(h, stats.exceptions_caught.to_uint64())
  h = fnv1a_u64(h, view_cache.length().to_uint64())
  h
}
