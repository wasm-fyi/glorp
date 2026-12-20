// HDR Cubemap synthesis, bilinear face sampling, and GGX roughness mip prefiltering.

const ENV_BASE_RES : Int = 32
const PREFILTER_MIPS : Int = 5
const PREFILTER_SAMPLES : Int = 64

priv struct CubemapFace {
  res : Int
  r : FixedArray[Double]
  g : FixedArray[Double]
  b : FixedArray[Double]
}

priv struct Cubemap {
  res : Int
  faces : FixedArray[CubemapFace]
}

fn CubemapFace::new(res : Int) -> CubemapFace {
  let n = res * res
  {
    res,
    r: FixedArray::make(n, 0.0),
    g: FixedArray::make(n, 0.0),
    b: FixedArray::make(n, 0.0),
  }
}

fn Cubemap::new(res : Int) -> Cubemap {
  let faces = FixedArray::makei(6, fn(_i) { CubemapFace::new(res) })
  { res, faces }
}

/// Convert cubemap face index (0..5) and normalized uv in [-1, 1]^2 to unit direction.
fn face_uv_to_dir(face : Int, u : Double, v : Double) -> Vec3 {
  let d = match face {
    0 => Vec3::new(1.0, -v, -u)   // +X
    1 => Vec3::new(-1.0, -v, u)   // -X
    2 => Vec3::new(u, 1.0, v)     // +Y
    3 => Vec3::new(u, -1.0, -v)   // -Y
    4 => Vec3::new(u, -v, 1.0)    // +Z
    _ => Vec3::new(-u, -v, -1.0)  // -Z
  }
  d.norm()
}

/// Convert unit direction to (face, u in [0,1], v in [0,1]).
fn dir_to_face_uv(d : Vec3) -> (Int, Double, Double) {
  let ax = d.x.abs()
  let ay = d.y.abs()
  let az = d.z.abs()
  if ax >= ay && ax >= az {
    if d.x >= 0.0 {
      (0, 0.5 * (-d.z / ax + 1.0), 0.5 * (-d.y / ax + 1.0))
    } else {
      (1, 0.5 * (d.z / ax + 1.0), 0.5 * (-d.y / ax + 1.0))
    }
  } else if ay >= ax && ay >= az {
    if d.y >= 0.0 {
      (2, 0.5 * (d.x / ay + 1.0), 0.5 * (d.z / ay + 1.0))
    } else {
      (3, 0.5 * (d.x / ay + 1.0), 0.5 * (-d.z / ay + 1.0))
    }
  } else if d.z >= 0.0 {
    (4, 0.5 * (d.x / az + 1.0), 0.5 * (-d.y / az + 1.0))
  } else {
    (5, 0.5 * (-d.x / az + 1.0), 0.5 * (-d.y / az + 1.0))
  }
}

fn eval_procedural_hdr_sky(d : Vec3) -> Rgb {
  let sun_dir = Vec3::new(0.45, 0.55, -0.70).norm()
  let fill_dir = Vec3::new(-0.75, 0.35, 0.55).norm()

  let elev = clamp_d(d.y, -1.0, 1.0)
  let base = if elev >= 0.0 {
    let sky_zenith = Rgb::new(0.18, 0.42, 0.92)
    let sky_horizon = Rgb::new(0.85, 0.78, 0.68)
    let t = (1.0 - elev) * (1.0 - elev)
    sky_zenith.lerp(sky_horizon, t)
  } else {
    let ground_dark = Rgb::new(0.08, 0.07, 0.06)
    let ground_horz = Rgb::new(0.42, 0.36, 0.30)
    let t = 1.0 + elev
    ground_dark.lerp(ground_horz, t * t)
  }

  // Intense HDR solar disc + warm aureole
  let sdot = d.dot(sun_dir).max(0.0)
  let s8 = sdot * sdot * sdot * sdot * sdot * sdot * sdot * sdot
  let s64 = s8 * s8 * s8 * s8 * s8 * s8 * s8 * s8
  let sun_glow = Rgb::new(18.0, 14.5, 10.2).scale(s64)
    .add(Rgb::new(2.2, 1.6, 0.9).scale(s8))

  // Cool studio fill softbox panel
  let fdot = d.dot(fill_dir).max(0.0)
  let f16 = fdot * fdot * fdot * fdot
  let fill_box = Rgb::new(2.6, 3.8, 5.4).scale(f16 * f16 * f16 * f16)

  base.add(sun_glow).add(fill_box)
}

fn generate_env_cubemap() -> Cubemap {
  let cm = Cubemap::new(ENV_BASE_RES)
  let inv = 1.0 / ENV_BASE_RES.to_double()
  for f = 0; f < 6; f = f + 1 {
    let face = cm.faces[f]
    for y = 0; y < ENV_BASE_RES; y = y + 1 {
      let v = ((y.to_double() + 0.5) * inv) * 2.0 - 1.0
      for x = 0; x < ENV_BASE_RES; x = x + 1 {
        let u = ((x.to_double() + 0.5) * inv) * 2.0 - 1.0
        let dir = face_uv_to_dir(f, u, v)
        let c = eval_procedural_hdr_sky(dir)
        let idx = y * ENV_BASE_RES + x
        face.r[idx] = c.r
        face.g[idx] = c.g
        face.b[idx] = c.b
      }
    }
  }
  cm
}

fn Cubemap::sample_bilinear(self : Cubemap, dir : Vec3) -> Rgb {
  let (f, u, v) = dir_to_face_uv(dir)
  let face = self.faces[f]
  let res = self.res
  let fx = clamp_d(u * res.to_double() - 0.5, 0.0, (res - 1).to_double())
  let fy = clamp_d(v * res.to_double() - 0.5, 0.0, (res - 1).to_double())
  let x0 = fx.floor().to_int()
  let y0 = fy.floor().to_int()
  let x1 = if x0 + 1 < res { x0 + 1 } else { res - 1 }
  let y1 = if y0 + 1 < res { y0 + 1 } else { res - 1 }
  let tx = fx - x0.to_double()
  let ty = fy - y0.to_double()

  let i00 = y0 * res + x0
  let i10 = y0 * res + x1
  let i01 = y1 * res + x0
  let i11 = y1 * res + x1

  let w00 = (1.0 - tx) * (1.0 - ty)
  let w10 = tx * (1.0 - ty)
  let w01 = (1.0 - tx) * ty
  let w11 = tx * ty

  {
    r: face.r[i00] * w00 + face.r[i10] * w10 + face.r[i01] * w01 + face.r[i11] * w11,
    g: face.g[i00] * w00 + face.g[i10] * w10 + face.g[i01] * w01 + face.g[i11] * w11,
    b: face.b[i00] * w00 + face.b[i10] * w10 + face.b[i01] * w01 + face.b[i11] * w11,
  }
}

/// Downsample cubemap 2x2 box filter to build base mip chain for solid-angle prefilter bias.
fn downsample_cubemap(src : Cubemap) -> Cubemap {
  let dst_res = if src.res > 1 { src.res / 2 } else { 1 }
  let dst = Cubemap::new(dst_res)
  for f = 0; f < 6; f = f + 1 {
    let sf = src.faces[f]
    let df = dst.faces[f]
    for y = 0; y < dst_res; y = y + 1 {
      for x = 0; x < dst_res; x = x + 1 {
        let sx = x * 2
        let sy = y * 2
        let i00 = sy * src.res + sx
        let i10 = sy * src.res + (sx + 1)
        let i01 = (sy + 1) * src.res + sx
        let i11 = (sy + 1) * src.res + (sx + 1)
        let di = y * dst_res + x
        df.r[di] = 0.25 * (sf.r[i00] + sf.r[i10] + sf.r[i01] + sf.r[i11])
        df.g[di] = 0.25 * (sf.g[i00] + sf.g[i10] + sf.g[i01] + sf.g[i11])
        df.b[di] = 0.25 * (sf.b[i00] + sf.b[i10] + sf.b[i01] + sf.b[i11])
      }
    }
  }
  dst
}

fn sample_env_mip_trilinear(mips : FixedArray[Cubemap], dir : Vec3, lod : Double) -> Rgb {
  let max_lvl = mips.length() - 1
  let clod = clamp_d(lod, 0.0, max_lvl.to_double())
  let l0 = clod.floor().to_int()
  let l1 = if l0 + 1 <= max_lvl { l0 + 1 } else { max_lvl }
  let frac = clod - l0.to_double()
  let c0 = mips[l0].sample_bilinear(dir)
  let c1 = mips[l1].sample_bilinear(dir)
  c0.lerp(c1, frac)
}

fn prefilter_env_level(
  env_mips : FixedArray[Cubemap],
  out_res : Int,
  roughness : Double,
) -> Cubemap {
  let out = Cubemap::new(out_res)
  let inv = 1.0 / out_res.to_double()
  let sa_texel = 4.0 * PI / (6.0 * (ENV_BASE_RES * ENV_BASE_RES).to_double())
  let eff_rough = if roughness < 0.02 { 0.02 } else { roughness }

  for f = 0; f < 6; f = f + 1 {
    let face = out.faces[f]
    for y = 0; y < out_res; y = y + 1 {
      let v = ((y.to_double() + 0.5) * inv) * 2.0 - 1.0
      for x = 0; x < out_res; x = x + 1 {
        let u = ((x.to_double() + 0.5) * inv) * 2.0 - 1.0
        let n = face_uv_to_dir(f, u, v)
        let r_dir = n
        let v_dir = n

        let mut prefiltered = Rgb::zero()
        let mut total_weight = 0.0

        for i = 0; i < PREFILTER_SAMPLES; i = i + 1 {
          let (xi_x, xi_y) = hammersley(i, PREFILTER_SAMPLES)
          let h = importance_sample_ggx(xi_x, xi_y, n, eff_rough)
          let l = h.scale(2.0 * v_dir.dot(h)).add(v_dir.scale(-1.0)).norm()
          let ndotl = n.dot(l).max(0.0)
          if ndotl > 0.0 {
            let ndoth = n.dot(h).max(0.0)
            let hdotv = h.dot(v_dir).max(0.0)
            let d = distribution_ggx(ndoth, eff_rough)
            let pdf = d * ndoth / (4.0 * hdotv + 1.0e-4) + 1.0e-5
            let sa_sample = 1.0 / (PREFILTER_SAMPLES.to_double() * pdf + 1.0e-5)
            let mip_lvl = if roughness <= 0.01 {
              0.0
            } else {
              (0.5 * log2_d(sa_sample / sa_texel)).max(0.0)
            }
            let c = sample_env_mip_trilinear(env_mips, l, mip_lvl)
            prefiltered = prefiltered.add(c.scale(ndotl))
            total_weight = total_weight + ndotl
          }
        }

        let final_c = if total_weight > 0.0 {
          prefiltered.scale(1.0 / total_weight)
        } else {
          env_mips[0].sample_bilinear(r_dir)
        }
        let idx = y * out_res + x
        face.r[idx] = final_c.r
        face.g[idx] = final_c.g
        face.b[idx] = final_c.b
      }
    }
  }
  out
}
