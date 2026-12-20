fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn splitmix64(state : UInt64) -> UInt64 {
  let mut z = state + 0x9E3779B97F4A7C15UL
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

fn rand_unit(rng : UInt64) -> (UInt64, Double) {
  let next = splitmix64(rng)
  (next, (next >> 11).to_double() / 9007199254740992.0)
}

// Clustered initial sites inside [0, 1]^2 to heavily exercise Lloyd relaxation
fn init_clustered_square_sites(count : Int) -> Array[Site] {
  let sites : Array[Site] = []
  let mut rng = 0x566F726F6E6F69UL
  for i = 0; i < count; i = i + 1 {
    let (r1, u1) = rand_unit(rng)
    let (r2, u2) = rand_unit(r1)
    rng = r2
    // Bias initial sites strongly toward lower-left & center clusters
    let x = 0.08 + 0.84 * (u1 * u1 * 0.75 + u1 * 0.25)
    let y = 0.08 + 0.84 * (u2 * u2 * 0.75 + u2 * 0.25)
    sites.push({ x, y, id: i })
  }
  sites
}

// Initial sites inside a regular convex octagon centered at (0.5, 0.5)
fn make_octagon_domain() -> Array[Vec2] {
  let cx = 0.5
  let cy = 0.5
  let r = 0.48
  let s = r * 0.7071067811865475
  [
    { x: cx + r, y: cy },
    { x: cx + s, y: cy + s },
    { x: cx, y: cy + r },
    { x: cx - s, y: cy + s },
    { x: cx - r, y: cy },
    { x: cx - s, y: cy - s },
    { x: cx, y: cy - r },
    { x: cx + s, y: cy - s },
  ]
}

fn init_octagon_sites(count : Int) -> Array[Site] {
  let sites : Array[Site] = []
  let mut rng = 0x4C6C6F7964435654UL
  while sites.length() < count {
    let (r1, u1) = rand_unit(rng)
    let (r2, u2) = rand_unit(r1)
    rng = r2
    let x = 0.05 + 0.90 * u1
    let y = 0.05 + 0.90 * u2
    let dx = (x - 0.5).abs()
    let dy = (y - 0.5).abs()
    // Keep strictly inside octagon radius 0.45
    if dx <= 0.45 && dy <= 0.45 && (dx + dy) <= 0.45 * 1.41421356 {
      sites.push({ x, y, id: sites.length() })
    }
  }
  sites
}

fn mix_stats(h0 : UInt64, stats : LloydStats, sites : Array[Site]) -> UInt64 {
  let mut h = h0
  for i = 0; i < stats.energies.length(); i = i + 1 {
    h = fnv1a_u64(h, stats.energies[i].reinterpret_as_uint64())
  }
  h = fnv1a_u64(h, stats.mean_area.reinterpret_as_uint64())
  h = fnv1a_u64(h, stats.area_stddev.reinterpret_as_uint64())
  h = fnv1a_u64(h, stats.min_nn_dist.reinterpret_as_uint64())
  h = fnv1a_u64(h, stats.avg_valence.reinterpret_as_uint64())
  h = fnv1a_u64(h, stats.total_displacement.reinterpret_as_uint64())
  for i = 0; i < sites.length(); i = i + 2 {
    h = fnv1a_u64(h, sites[i].x.reinterpret_as_uint64())
    h = fnv1a_u64(h, sites[i].y.reinterpret_as_uint64())
  }
  h
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // Run 1: Uniform blue-noise CVT on unit square (220 sites, 20 Lloyd iterations)
  let sq_domain : Array[Vec2] = [
    { x: 0.0, y: 0.0 },
    { x: 1.0, y: 0.0 },
    { x: 1.0, y: 1.0 },
    { x: 0.0, y: 1.0 },
  ]
  let sq_sites = init_clustered_square_sites(220)
  let sq_stats = run_lloyd_relaxation(sq_sites, sq_domain, 20, false)
  h = mix_stats(h, sq_stats, sq_sites)

  // Run 2: Density-weighted adaptive CVT on convex octagon (160 sites, 16 Lloyd iterations)
  let oct_domain = make_octagon_domain()
  let oct_sites = init_octagon_sites(160)
  let oct_stats = run_lloyd_relaxation(oct_sites, oct_domain, 16, true)
  h = mix_stats(h, oct_stats, oct_sites)

  h
}
