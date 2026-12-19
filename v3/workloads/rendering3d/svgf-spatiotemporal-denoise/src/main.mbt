const WIDTH : Int = 44
const HEIGHT : Int = 32
const FRAMES : Int = 4

fn fnv1a_byte(h : UInt64, b : Byte) -> UInt64 {
  (h ^ b.to_uint64()) * 1099511628211UL
}

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 31)
}

pub fn benchmark() -> UInt64 {
  let rng = Pcg32::new(0x5356474644454E4FUL, 0x000000000000CAFEUL)
  let buf = @buffer.Buffer(capacity=WIDTH * HEIGHT * 3)
  let frame_stats : @hashmap.HashMap[Int, Int] = @hashmap.HashMap([], capacity=8)

  let mut prev_cam : Camera? = None
  let mut prev_gbuf : Array[GBufferPixel]? = None
  let mut prev_hist : Array[SvgfHistoryPixel]? = None
  let mut final_hdr : Array[Vec3] = Array::make(WIDTH * HEIGHT, Vec3::zero())
  let mut final_gbuf : Array[GBufferPixel] = []

  let mut total_disocc = 0
  let mut total_var_fb = 0
  let mut total_taps = 0

  for f = 0; f < FRAMES; f = f + 1 {
    let scene = Scene::build(f)
    let cam = Camera::for_frame(f, WIDTH, HEIGHT)
    let gbuf = render_1spp_gbuffer(scene, cam, prev_cam, rng)
    let t_res = temporal_reproject_and_variance(gbuf, prev_gbuf, prev_hist, WIDTH, HEIGHT)
    let (denoised_irrad, next_hist, taps) = atrous_denoise_5pass(gbuf, t_res, WIDTH, HEIGHT)

    total_disocc = total_disocc + t_res.disocclusions
    total_var_fb = total_var_fb + t_res.spatial_var_fallbacks
    total_taps = total_taps + taps
    frame_stats.set(f, taps)

    prev_cam = Some(cam)
    prev_gbuf = Some(gbuf)
    prev_hist = Some(next_hist)
    final_hdr = denoised_irrad
    final_gbuf = gbuf
  }

  for i = 0; i < WIDTH * HEIGHT; i = i + 1 {
    let g = final_gbuf[i]
    let remod = if g.valid && g.mesh_id != 99 {
      final_hdr[i].mul(g.albedo)
    } else {
      final_hdr[i]
    }
    let mapped = aces_tonemap(remod)
    let r = clamp_d(mapped.x * 255.0 + 0.5, 0.0, 255.0).to_int().to_byte()
    let gr = clamp_d(mapped.y * 255.0 + 0.5, 0.0, 255.0).to_int().to_byte()
    let b = clamp_d(mapped.z * 255.0 + 0.5, 0.0, 255.0).to_int().to_byte()
    buf.write_byte(r)
    buf.write_byte(gr)
    buf.write_byte(b)
  }

  let bytes = buf.to_bytes()
  let mut h : UInt64 = 14695981039346656037UL
  for i = 0; i < bytes.length(); i = i + 1 {
    h = fnv1a_byte(h, bytes[i])
  }
  h = fnv1a_u64(h, total_disocc.to_uint64())
  h = fnv1a_u64(h, total_var_fb.to_uint64())
  h = fnv1a_u64(h, total_taps.to_uint64())
  h = fnv1a_u64(h, frame_stats.length().to_uint64())
  h
}
