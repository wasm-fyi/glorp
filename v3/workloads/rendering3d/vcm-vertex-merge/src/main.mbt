const WIDTH : Int = 28
const HEIGHT : Int = 28
const ITERATIONS : Int = 3

fn fnv1a_byte(h : UInt64, b : Byte) -> UInt64 {
  (h ^ b.to_uint64()) * 1099511628211UL
}

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 31)
}

pub fn benchmark() -> UInt64 {
  let rng = Pcg32::new(0x56434D5F55505333UL, 0x000000000000C0DEUL)
  let scene = Scene::build_caustic_box()
  let cam = Camera::new(WIDTH, HEIGHT)
  let n_pixels = WIDTH * HEIGHT
  let framebuffer : Array[Vec3] = Array::make(n_pixels, Vec3::zero())
  let stats = VcmStats::new()
  let base_radius = 0.045 * scene.scene_radius

  for iter = 0; iter < ITERATIONS; iter = iter + 1 {
    let mis = MisParams::for_iteration(iter, n_pixels, base_radius)

    // Stage A: Light Subpaths + Light Tracing camera splats
    let (light_verts, starts, ends) = trace_light_subpaths(
      scene, cam, mis, n_pixels, rng, framebuffer, stats,
    )

    // Stage B: Build Spatial Hash Grid over light vertices for Photon Merging (VM)
    let grid = LightHashGrid::build(light_verts, mis.merge_radius)

    // Stage C: Camera Subpaths + NEE + BDPT Vertex Connection (VC) + Photon Vertex Merging (VM)
    trace_camera_subpaths(
      scene, cam, mis, light_verts, starts, ends, grid, rng, framebuffer, stats,
    )
  }

  // Tone-map accumulated VCM radiance into @buffer.Buffer and compute 64-bit FNV-1a checksum
  let buf = @buffer.Buffer(capacity=n_pixels * 3)
  let inv_iter = 1.0 / ITERATIONS.to_double()
  for i = 0; i < n_pixels; i = i + 1 {
    let mapped = aces_tonemap(framebuffer[i].scale(inv_iter))
    let r = clamp_d(mapped.x * 255.0 + 0.5, 0.0, 255.0).to_int().to_byte()
    let g = clamp_d(mapped.y * 255.0 + 0.5, 0.0, 255.0).to_int().to_byte()
    let b = clamp_d(mapped.z * 255.0 + 0.5, 0.0, 255.0).to_int().to_byte()
    buf.write_byte(r)
    buf.write_byte(g)
    buf.write_byte(b)
  }

  let bytes = buf.to_bytes()
  let mut h : UInt64 = 14695981039346656037UL
  for i = 0; i < bytes.length(); i = i + 1 {
    h = fnv1a_byte(h, bytes[i])
  }
  h = fnv1a_u64(h, stats.light_vertices.to_uint64())
  h = fnv1a_u64(h, stats.light_splats.to_uint64())
  h = fnv1a_u64(h, stats.nee_hits.to_uint64())
  h = fnv1a_u64(h, stats.vc_connections.to_uint64())
  h = fnv1a_u64(h, stats.vm_merges.to_uint64())
  h = fnv1a_u64(h, stats.tir_events.to_uint64())
  h
}
