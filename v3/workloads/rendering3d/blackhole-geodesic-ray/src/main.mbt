// ============================================================================
// Blackhole Geodesic Raytracer - Benchmark Entrypoint
// Pure, idempotent, zero imports, Wasm 3.0 GC + typed-func-refs + tail-call + exceptions.
// ============================================================================

fn hash_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn render_camera(
  metric : BlackHoleMetric,
  cam_pos : Vec3,
  look_at : Vec3,
  width : Int,
  height : Int,
  fov_tan : Double,
  turbulence_fn : (Double, Double) -> Double,
) -> (UInt64, Int, Int, Int) {
  let fwd = look_at.sub(cam_pos).normalized()
  let world_up = Vec3::new(0.0, 1.0, 0.0)
  let right = fwd.cross(world_up).normalized()
  let up = right.cross(fwd).normalized()
  let aspect = width.to_double() / height.to_double()

  let mut h : UInt64 = 0xcbf29ce484222325UL
  let mut hits_horizon = 0
  let mut hits_disk = 0
  let mut hits_sky = 0

  for py = 0; py < height; py = py + 1 {
    let ndc_y = (1.0 - 2.0 * (py.to_double() + 0.5) / height.to_double()) * fov_tan
    for px = 0; px < width; px = px + 1 {
      let ndc_x = (2.0 * (px.to_double() + 0.5) / width.to_double() - 1.0) * aspect * fov_tan
      let ray_dir = fwd.add(right.scale(ndc_x)).add(up.scale(ndc_y)).normalized()
      let trace = integrate_photon(metric, cam_pos, ray_dir, 180)

      let (r, g, b) = match trace.outcome {
        CapturedHorizon => {
          hits_horizon = hits_horizon + 1
          (0.0, 0.0, 0.0)
        }
        HitDisk => {
          hits_disk = hits_disk + 1
          shade_doppler_disk(metric, trace.hit_pos, trace.exit_dir, turbulence_fn)
        }
        EscapedSky => {
          hits_sky = hits_sky + 1
          shade_lensed_sky(metric, trace.exit_dir, trace.min_radius)
        }
      }

      // Quantize pixel RGB to 8-bit sRGB-ish integers for cross-engine bit-exactness
      let rq = clamp_d(r * 255.0, 0.0, 255.0).round().to_int()
      let gq = clamp_d(g * 255.0, 0.0, 255.0).round().to_int()
      let bq = clamp_d(b * 255.0, 0.0, 255.0).round().to_int()
      let packed = ((rq << 16) | (gq << 8) | bq).to_uint64()
      h = hash_mix(h, packed ^ (trace.steps.to_uint64() << 24))
    }
  }
  (h, hits_horizon, hits_disk, hits_sky)
}

pub fn benchmark() -> UInt64 {
  // Typed closure for magneto-rotational accretion disk spiral turbulence
  let turb_schwarzschild = fn(r : Double, phi : Double) -> Double {
    let ring = 0.72 + 0.28 * @math.sin(r * 2.3 + phi * 2.0)
    let fine = 0.85 + 0.15 * @math.cos(r * 6.5 - phi * 3.0)
    ring * fine
  }
  let turb_kerr = fn(r : Double, phi : Double) -> Double {
    let ring = 0.70 + 0.30 * @math.sin(r * 2.8 + phi * 3.0)
    let fine = 0.82 + 0.18 * @math.cos(r * 7.2 - phi * 4.0)
    ring * fine
  }

  let m_schw = BlackHoleMetric::new(1.0, 0.0)
  let (h1, hor1, dsk1, sky1) = render_camera(
    m_schw,
    Vec3::new(0.0, 4.2, -22.0),
    Vec3::new(0.0, 0.0, 0.0),
    48,
    32,
    0.42,
    turb_schwarzschild,
  )

  let m_kerr = BlackHoleMetric::new(1.0, 0.92)
  let (h2, hor2, dsk2, sky2) = render_camera(
    m_kerr,
    Vec3::new(1.5, 2.6, -19.5),
    Vec3::new(0.0, 0.0, 0.0),
    48,
    32,
    0.44,
    turb_kerr,
  )

  if hor1 <= 0 || dsk1 <= 0 || sky1 <= 0 || hor2 <= 0 || dsk2 <= 0 || sky2 <= 0 {
    abort("blackhole raytracer missing shadow/disk/sky hits")
  }

  let mut h = hash_mix(h1, h2)
  h = hash_mix(h, hor1.to_uint64())
  h = hash_mix(h, dsk1.to_uint64())
  h = hash_mix(h, sky1.to_uint64())
  h = hash_mix(h, hor2.to_uint64())
  h = hash_mix(h, dsk2.to_uint64())
  h = hash_mix(h, sky2.to_uint64())
  h
}
