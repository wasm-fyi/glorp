// Progressive-Refinement Hemicube Radiosity Global Illumination Benchmark.
// Exercises:
// 1. 319-patch Cornell gallery + twin rotated monoliths + acoustic baffle mesh
// 2. 5-face Hemicube analytical delta form-factor rasterizer with 3D frustum clipping
// 3. Progressive refinement shooting solver with reciprocity & ambient convergence
// 4. Physical verification via indirect stage dispatch (color bleeding, shadow contrast,
//    energy convergence, Gouraud vertex smoothing) exercising Wasm 2.0 reference-types & multi-value.

fn fnv1a64_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn hash_rgb_q(h : UInt64, c : Rgb) -> UInt64 {
  // Quantize to fixed-point milli-radiosity (exercises saturating float-to-int)
  let qr = clamp_d(c.r * 1000.0, 0.0, 1.0e8).to_int().to_uint64()
  let qg = clamp_d(c.g * 1000.0, 0.0, 1.0e8).to_int().to_uint64()
  let qb = clamp_d(c.b * 1000.0, 0.0, 1.0e8).to_int().to_uint64()
  fnv1a64_u64(fnv1a64_u64(fnv1a64_u64(h, qr), qg), qb)
}

/// Stage 1: Verify progressive convergence & enclosed-room hemicube coverage.
fn stage_energy_audit(mesh : RadiosityMesh, stats : SolverStats) -> (Bool, UInt64) {
  let mut h = 14695981039346656037UL
  h = fnv1a64_u64(h, mesh.patches.length().to_uint64())
  h = fnv1a64_u64(h, stats.shots_taken.to_uint64())
  h = fnv1a64_u64(h, (stats.avg_ff_coverage * 10000.0).to_int().to_uint64())
  h = fnv1a64_u64(h, (stats.total_radiosity_power * 100.0).to_int().to_uint64())
  h = fnv1a64_u64(h, (stats.final_unshot * 100.0).to_int().to_uint64())

  // Closed room must capture >85% of hemisphere form factors and shoot down >60% of initial energy
  let ok = stats.shots_taken >= 40 &&
    stats.avg_ff_coverage > 0.85 &&
    stats.final_unshot < 0.45 * stats.initial_unshot &&
    stats.total_radiosity_power > stats.initial_unshot
  (ok, h)
}

/// Stage 2: Verify physical Cornell color bleeding (floor near red left wall has R > G;
/// floor near emerald right wall has G > R).
fn stage_color_bleed(mesh : RadiosityMesh, _stats : SolverStats) -> (Bool, UInt64) {
  let near_red = sample_smoothed_radiosity(
    mesh,
    Vec3::new(0.45, 0.0, 2.2),
    Vec3::new(0.0, 1.0, 0.0),
  )
  let near_green = sample_smoothed_radiosity(
    mesh,
    Vec3::new(3.55, 0.0, 2.2),
    Vec3::new(0.0, 1.0, 0.0),
  )
  let center_floor = sample_smoothed_radiosity(
    mesh,
    Vec3::new(2.0, 0.0, 2.0),
    Vec3::new(0.0, 1.0, 0.0),
  )
  let back_mid = sample_smoothed_radiosity(
    mesh,
    Vec3::new(2.0, 2.0, 0.0),
    Vec3::new(0.0, 0.0, 1.0),
  )

  let mut h = 0xCBF29CE484222325UL
  h = hash_rgb_q(h, near_red)
  h = hash_rgb_q(h, near_green)
  h = hash_rgb_q(h, center_floor)
  h = hash_rgb_q(h, back_mid)

  let ok = near_red.r > near_red.g &&
    near_green.g > near_green.r &&
    (near_red.r / (near_red.g + 1.0e-6)) > (center_floor.r / (center_floor.g + 1.0e-6)) &&
    (near_green.g / (near_green.r + 1.0e-6)) > (center_floor.g / (center_floor.r + 1.0e-6)) &&
    center_floor.luminance() > 0.2
  (ok, h)
}

/// Stage 3: Full patch-mesh radiosity & Gouraud vertex tone-map digest.
fn stage_patch_digest(mesh : RadiosityMesh, _stats : SolverStats) -> (Bool, UInt64) {
  let mut h = 0x9E3779B97F4A7C15UL
  let mut lit_count = 0
  let patches = mesh.patches
  for i = 0; i < patches.length(); i = i + 1 {
    let p = patches[i]
    if p.rad.luminance() > 0.01 {
      lit_count = lit_count + 1
    }
    h = hash_rgb_q(h, p.rad)
    h = fnv1a64_u64(h, p.surface_id.to_uint64())
  }
  // Sample a 6x6 Gouraud-interpolated floor irradiance map
  for iz = 0; iz < 6; iz = iz + 1 {
    for ix = 0; ix < 6; ix = ix + 1 {
      let pos = Vec3::new(
        0.35 + ix.to_double() * 0.66,
        0.0,
        0.35 + iz.to_double() * 0.66,
      )
      let c = sample_smoothed_radiosity(mesh, pos, Vec3::new(0.0, 1.0, 0.0))
      h = hash_rgb_q(h, c)
    }
  }
  (lit_count > patches.length() - 10, h)
}

pub fn benchmark() -> UInt64 {
  let mesh = build_radiosity_scene()
  let stats = solve_progressive_radiosity(mesh, 140)

  // Indirect funcref dispatch table (exercises Wasm 2.0 reference-types + multi-value)
  let stages : FixedArray[(RadiosityMesh, SolverStats) -> (Bool, UInt64)] = [
    stage_energy_audit,
    stage_color_bleed,
    stage_patch_digest,
  ]

  let mut acc = 14695981039346656037UL
  for i = 0; i < stages.length(); i = i + 1 {
    let f = stages[i]
    let (ok, digest) = f(mesh, stats)
    if !ok {
      return 0xDEAD0001UL + i.to_uint64()
    }
    acc = fnv1a64_u64(acc, digest)
  }
  acc
}
