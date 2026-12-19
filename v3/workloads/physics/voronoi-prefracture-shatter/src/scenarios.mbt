// ============================================================================
// Pre-Fractured Architectural Wall & Pillar Shatter Scenarios
//   1. Pre-Fractured Retaining Wall with Window Opening (Wrecking Ball Impact)
//   2. Fluted 12-Sided Stone Column under Eccentric Seismic Shear
//   3. Multi-Bay Barrier Wall under Dual Simultaneous Blast Impulses
// ============================================================================

pub struct ShatterScenarioResult {
  id : Int
  shard_count : Int
  bond_count : Int
  broken_bonds : Int
  detached_clusters : Int
  exceptions_handled : Int
  falling_mass : Double
  anchored_mass : Double
  debris_ke : Double
  disp_checksum : Double
}

fn summarize(id : Int, g : PrefractureGraph, ke : Double) -> ShatterScenarioResult {
  let mut disp = 0.0
  for i = 0; i < g.shards.length(); i = i + 1 {
    let sh = g.shards[i]
    let wp = sh.centroid.add(sh.pos)
    let w = ((i % 7) + 1).to_double() * 0.1
    disp = disp + (wp.x * 1.1 + wp.y * 1.7 + wp.z * 2.3) * w
  }
  {
    id,
    shard_count: g.shards.length(),
    bond_count: g.bonds.length(),
    broken_bonds: g.broken_count,
    detached_clusters: g.detached_clusters,
    exceptions_handled: g.exceptions_handled,
    falling_mass: g.falling_mass,
    anchored_mass: g.anchored_mass,
    debris_ke: ke,
    disp_checksum: disp,
  }
}

/// Scenario 1: Pre-fractured masonry wall (with carved window arch zone) hit by ball.
pub fn run_wall_shatter() -> ShatterScenarioResult {
  let rng = SplitMix64::new(0x11a11b001UL)
  let wall_box = ConvexCell::box_at(Vec3::new(0.0, 1.5, 0.0), 2.2, 1.5, 0.25)
  let seeds : Array[Vec3] = []
  for ix = 0; ix < 6; ix = ix + 1 {
    for iy = 0; iy < 5; iy = iy + 1 {
      let cx = -1.85 + ix.to_double() * 0.74 + rng.next_range(-0.18, 0.18)
      let cy = 0.30 + iy.to_double() * 0.60 + rng.next_range(-0.14, 0.14)
      let cz = rng.next_range(-0.12, 0.12)
      // Carve central window cutout region (triggers intentional degenerate/skip regions)
      if abs_d(cx) < 0.48 && cy > 1.05 && cy < 2.05 {
        continue
      }
      seeds.push(Vec3::new(cx, cy, cz))
    }
  }
  // Deliberately include two out-of-bounds/duplicate seeds to exercise DegenerateShard exception handling
  seeds.push(seeds[0])

  let anchor_fn = fn(c : Vec3) -> Bool { c.y < 0.55 || abs_d(c.x) > 1.9 }
  let graph = build_prefracture_graph([wall_box], seeds, 2300.0, 420.0, anchor_fn)

  let criterion = fn(bond : JointBond, stress : Double, _mass_sum : Double) -> Bool {
    stress > bond.cohesive_strength * 0.75
  }
  graph.apply_impact_and_shatter(
    Vec3::new(0.35, 1.65, -0.2),
    Vec3::new(260.0, 50.0, 1450.0),
    0.84,
    criterion,
  )
  let ke = graph.split_and_simulate_debris(
    Vec3::new(0.35, 1.65, -0.2),
    Vec3::new(220.0, 40.0, 950.0),
    35,
    1.0 / 60.0,
  )
  summarize(1, graph, ke)
}

/// Scenario 2: Fluted 12-sided stone pillar pre-fractured into 32 Voronoi shards.
pub fn run_pillar_shatter() -> ShatterScenarioResult {
  let rng = SplitMix64::new(0x9111a4202UL)
  let pillar = ConvexCell::prism_at(Vec3::new(0.0, 2.0, 0.0), 12, 0.58, 2.0)
  let seeds : Array[Vec3] = []
  for iy = 0; iy < 8; iy = iy + 1 {
    let y = 0.25 + iy.to_double() * 0.50
    for k = 0; k < 4; k = k + 1 {
      let ang = k.to_double() * 1.5707963 + iy.to_double() * 0.45 + rng.next_range(-0.2, 0.2)
      let rad = rng.next_range(0.12, 0.42)
      seeds.push(Vec3::new(rad * @math.cos(ang), y + rng.next_range(-0.1, 0.1), rad * @math.sin(ang)))
    }
  }

  let anchor_fn = fn(c : Vec3) -> Bool { c.y < 0.65 || c.y > 3.55 }
  let graph = build_prefracture_graph([pillar], seeds, 2650.0, 380.0, anchor_fn)

  let criterion = fn(bond : JointBond, stress : Double, mass_sum : Double) -> Bool {
    stress + mass_sum * 0.35 > bond.cohesive_strength
  }
  graph.apply_impact_and_shatter(
    Vec3::new(-0.45, 2.1, 0.15),
    Vec3::new(1450.0, -180.0, 360.0),
    0.86,
    criterion,
  )
  let ke = graph.split_and_simulate_debris(
    Vec3::new(-0.45, 2.1, 0.15),
    Vec3::new(820.0, -140.0, 260.0),
    35,
    1.0 / 60.0,
  )
  summarize(2, graph, ke)
}

/// Scenario 3: Multi-bay barrier panel under dual blast waves.
pub fn run_dual_blast_barrier() -> ShatterScenarioResult {
  let rng = SplitMix64::new(0xdeadbeef303UL)
  let panel = ConvexCell::box_at(Vec3::new(0.0, 1.25, 0.0), 2.5, 1.25, 0.30)
  let seeds : Array[Vec3] = []
  for ix = 0; ix < 7; ix = ix + 1 {
    for iy = 0; iy < 4; iy = iy + 1 {
      let cx = -2.1 + ix.to_double() * 0.70 + rng.next_range(-0.16, 0.16)
      let cy = 0.30 + iy.to_double() * 0.62 + rng.next_range(-0.12, 0.12)
      let cz = rng.next_range(-0.14, 0.14)
      seeds.push(Vec3::new(cx, cy, cz))
    }
  }

  let anchor_fn = fn(c : Vec3) -> Bool { c.y < 0.45 }
  let graph = build_prefracture_graph([panel], seeds, 2400.0, 410.0, anchor_fn)

  let criterion = fn(bond : JointBond, stress : Double, _mass_sum : Double) -> Bool {
    stress > bond.cohesive_strength * 0.80
  }
  graph.apply_impact_and_shatter(
    Vec3::new(-1.1, 1.35, -0.25),
    Vec3::new(220.0, 110.0, 1250.0),
    0.82,
    criterion,
  )
  graph.apply_impact_and_shatter(
    Vec3::new(1.15, 1.55, 0.25),
    Vec3::new(-240.0, 130.0, -1280.0),
    0.82,
    criterion,
  )
  let ke = graph.split_and_simulate_debris(
    Vec3::new(0.0, 1.45, 0.0),
    Vec3::new(0.0, 180.0, 680.0),
    35,
    1.0 / 60.0,
  )
  summarize(3, graph, ke)
}
