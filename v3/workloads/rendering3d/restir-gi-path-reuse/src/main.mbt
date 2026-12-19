const WIDTH : Int = 36
const HEIGHT : Int = 28
const FRAMES : Int = 3

fn fnv1a_byte(h : UInt64, b : Byte) -> UInt64 {
  (h ^ b.to_uint64()) * 1099511628211UL
}

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 31)
}

pub fn benchmark() -> UInt64 {
  let rng = Pcg32::new(0x5245535449524749UL, 0x0000000000001337UL)
  let spatial_cache : @hashmap.HashMap[Int, Vec3] = @hashmap.HashMap([], capacity=256)
  let accum : Array[Vec3] = Array::make(WIDTH * HEIGHT, Vec3::zero())

  let mut prev_cam : Camera? = None
  let mut prev_gbuf : Array[GBufferPixel]? = None
  let mut prev_res : Array[GiReservoir]? = None

  let mut total_valid_samples = 0
  let mut total_vis_rays = 0
  let mut total_jac_rejects = 0
  let mut total_m = 0

  for frame = 0; frame < FRAMES; frame = frame + 1 {
    let scene = Scene::build(frame)
    let cam = Camera::for_frame(frame, WIDTH, HEIGHT)

    // 1. Primary G-buffer + motion reprojection
    let gbuf = build_gbuffer(scene, cam, prev_cam, WIDTH, HEIGHT)

    // 2. Initial 1-bounce indirect sample point tracing + NEE
    let (res0, direct, valid_s) = initial_gi_sampling_pass(scene, gbuf, rng, spatial_cache)
    total_valid_samples = total_valid_samples + valid_s

    // 3. Temporal Jacobian reuse pass
    let res1 = match (prev_res, prev_gbuf) {
      (Some(pr), Some(pg)) => {
        let (tr, jr) = temporal_gi_reuse_pass(res0, pr, gbuf, pg, WIDTH, HEIGHT, rng)
        total_jac_rejects = total_jac_rejects + jr
        tr
      }
      _ => res0
    }

    // 4. Two-pass Spatial Jacobian + Visibility reuse
    let (res2, vr1, jr1) = spatial_gi_reuse_pass(scene, res1, gbuf, WIDTH, HEIGHT, 7.0, 4, rng)
    let (res3, vr2, jr2) = spatial_gi_reuse_pass(scene, res2, gbuf, WIDTH, HEIGHT, 4.0, 3, rng)
    total_vis_rays = total_vis_rays + vr1 + vr2
    total_jac_rejects = total_jac_rejects + jr1 + jr2

    // 5. Final shading
    let frame_hdr = shade_gi_frame(res3, direct, gbuf)
    for i = 0; i < accum.length(); i = i + 1 {
      accum[i] = accum[i].add(frame_hdr[i])
      if res3[i].sample.valid {
        total_m = total_m + res3[i].m
      }
    }

    prev_cam = Some(cam)
    prev_gbuf = Some(gbuf)
    prev_res = Some(res3)
  }

  // Serialize quantized tone-mapped RGB framebuffer into @buffer.Buffer + hash
  let buf = @buffer.Buffer(capacity=WIDTH * HEIGHT * 3)
  let inv_f = 1.0 / FRAMES.to_double()
  for i = 0; i < accum.length(); i = i + 1 {
    let mapped = aces_tonemap(accum[i].scale(inv_f))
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
  h = fnv1a_u64(h, total_valid_samples.to_uint64())
  h = fnv1a_u64(h, total_vis_rays.to_uint64())
  h = fnv1a_u64(h, total_jac_rejects.to_uint64())
  h = fnv1a_u64(h, total_m.to_uint64())
  h = fnv1a_u64(h, spatial_cache.length().to_uint64())
  h
}
