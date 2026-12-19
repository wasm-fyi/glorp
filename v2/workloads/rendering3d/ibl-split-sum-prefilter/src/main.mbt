// Epic Games Split-Sum IBL Preprocessor Benchmark Entrypoint.

fn fnv1a64_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn quant_u64(x : Double, scale : Double) -> UInt64 {
  let clamped = clamp_d(x * scale, -1.0e8, 1.0e8)
  clamped.to_int().to_uint64()
}

pub fn benchmark() -> UInt64 {
  // 1. Build base HDR cubemap and mip chain for solid-angle prefilter bias
  let base_env = generate_env_cubemap()
  let m1 = downsample_cubemap(base_env)
  let m2 = downsample_cubemap(m1)
  let m3 = downsample_cubemap(m2)
  let m4 = downsample_cubemap(m3)
  let env_mips : FixedArray[Cubemap] = [base_env, m1, m2, m3, m4]

  // 2. Convolve 5 GGX roughness prefiltered cubemap mips (16x16 .. 1x1)
  let prefilter_mips : FixedArray[Cubemap] = [
    prefilter_env_level(env_mips, 16, 0.0),
    prefilter_env_level(env_mips, 8, 0.25),
    prefilter_env_level(env_mips, 4, 0.5),
    prefilter_env_level(env_mips, 2, 0.75),
    prefilter_env_level(env_mips, 1, 1.0),
  ]

  // 3. Build 256x256 2D Split-Sum BRDF LUT
  let lut = build_brdf_lut()

  // Physical invariants:
  // (a) Smooth grazing/normal BRDF LUT should have high scale A (>0.75) and small bias B
  let (a_smooth, b_smooth) = lut.sample(0.9, 0.1)
  if a_smooth < 0.75 || b_smooth < 0.0 || b_smooth > 0.15 {
    return 0xDEAD0020UL
  }
  // (b) Smooth prefiltered mip peak sun brightness must exceed diffuse rough mip peak
  let sun_dir = Vec3::new(0.45, 0.55, -0.70).norm()
  let spec_sharp = prefilter_mips[0].sample_bilinear(sun_dir).luminance()
  let spec_rough = prefilter_mips[4].sample_bilinear(sun_dir).luminance()
  if spec_sharp <= spec_rough {
    return 0xDEAD0021UL
  }

  // 4. Evaluate Split-Sum specular IBL across 64 metallic/roughness surface probes
  let mut h = 14695981039346656037UL

  for p = 0; p < 64; p = p + 1 {
    let rough = (p % 8).to_double() / 7.0
    let metallic = ((p / 8) % 2).to_double()
    let ndotv = 0.12 + 0.85 * ((p / 16).to_double() / 3.0)
    let r_vec = Vec3::new(
      (p % 5).to_double() * 0.3 - 0.6,
      0.2 + (p % 3).to_double() * 0.35,
      -0.8 + (p % 4).to_double() * 0.25,
    ).norm()

    let env_c = sample_env_mip_trilinear(prefilter_mips, r_vec, rough * 4.0)
    let (scale_a, bias_b) = lut.sample(ndotv, rough)

    let f0_r = 0.04 + (0.95 - 0.04) * metallic
    let f0_g = 0.04 + (0.72 - 0.04) * metallic
    let f0_b = 0.04 + (0.28 - 0.04) * metallic

    let rad_r = env_c.r * (f0_r * scale_a + bias_b)
    let rad_g = env_c.g * (f0_g * scale_a + bias_b)
    let rad_b = env_c.b * (f0_b * scale_a + bias_b)

    h = fnv1a64_u64(h, quant_u64(rad_r, 10000.0))
    h = fnv1a64_u64(h, quant_u64(rad_g, 10000.0))
    h = fnv1a64_u64(h, quant_u64(rad_b, 10000.0))
  }

  // Fold prefilter mip texels and 256x256 LUT samples into checksum
  for lvl = 0; lvl < PREFILTER_MIPS; lvl = lvl + 1 {
    let cm = prefilter_mips[lvl]
    for f = 0; f < 6; f = f + 1 {
      let face = cm.faces[f]
      let n = cm.res * cm.res
      let stride = if n > 16 { n / 16 } else { 1 }
      for k = 0; k < n; k = k + stride {
        h = fnv1a64_u64(h, quant_u64(face.r[k], 1000.0))
        h = fnv1a64_u64(h, quant_u64(face.g[k], 1000.0))
        h = fnv1a64_u64(h, quant_u64(face.b[k], 1000.0))
      }
    }
  }

  for y = 0; y < LUT_SIZE; y = y + 8 {
    for x = 0; x < LUT_SIZE; x = x + 8 {
      let idx = y * LUT_SIZE + x
      h = fnv1a64_u64(h, quant_u64(lut.scale_a[idx], 100000.0))
      h = fnv1a64_u64(h, quant_u64(lut.bias_b[idx], 100000.0))
    }
  }

  h
}
