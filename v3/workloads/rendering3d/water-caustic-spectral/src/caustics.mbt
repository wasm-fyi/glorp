// Snell refraction throwing TotalInternalReflection when critical angle is exceeded
fn refract_ray(inc : Vec3, normal : Vec3, eta : Double) -> Vec3 raise OpticsError {
  let cos_i = -inc.dot(normal)
  let k = 1.0 - eta * eta * (1.0 - cos_i * cos_i)
  if k < 0.0 {
    raise TotalInternalReflection
  }
  let term = eta * cos_i - k.sqrt()
  inc.scale(eta).add(normal.scale(term)).norm()
}

// Tail-recursive ray-seabed heightfield marcher
fn intersect_seabed(ro : Vec3, rd : Vec3, t_cur : Double, step_sz : Double, depth : Int) -> (Vec3, Double)? {
  if depth >= 36 || t_cur > 14.0 {
    return None
  }
  let p = ro.add(rd.scale(t_cur))
  let fh = seabed_height(p.x, p.z)
  if p.y <= fh {
    // Refine once linearly with previous step
    let prev_t = if t_cur > step_sz { t_cur - step_sz } else { 0.0 }
    let p0 = ro.add(rd.scale(prev_t))
    let f0 = seabed_height(p0.x, p0.z)
    let d0 = p0.y - f0
    let d1 = p.y - fh
    let frac = if (d0 - d1).abs() > 1.0e-9 { d0 / (d0 - d1) } else { 0.5 }
    let t_hit = prev_t + frac * (t_cur - prev_t)
    return Some((ro.add(rd.scale(t_hit)), t_hit))
  }
  intersect_seabed(ro, rd, t_cur + step_sz, step_sz, depth + 1)
}

fn splat_bilinear(
  map : Array[Double],
  res : Int,
  wx : Double,
  wz : Double,
  r_e : Double,
  g_e : Double,
  b_e : Double,
) -> Unit {
  let u = (wx + 4.0) / 8.0 * (res - 1).to_double()
  let v = (wz + 4.0) / 8.0 * (res - 1).to_double()
  if u < 0.0 || v < 0.0 || u >= (res - 1).to_double() || v >= (res - 1).to_double() {
    return
  }
  let ix = u.to_int()
  let iz = v.to_int()
  let fx = u - ix.to_double()
  let fz = v - iz.to_double()

  let w00 = (1.0 - fx) * (1.0 - fz)
  let w10 = fx * (1.0 - fz)
  let w01 = (1.0 - fx) * fz
  let w11 = fx * fz

  let add_px = fn(idx : Int, w : Double) {
    let base = idx * 3
    map[base] = map[base] + r_e * w
    map[base + 1] = map[base + 1] + g_e * w
    map[base + 2] = map[base + 2] + b_e * w
  }

  add_px(iz * res + ix, w00)
  add_px(iz * res + ix + 1, w10)
  add_px((iz + 1) * res + ix, w01)
  add_px((iz + 1) * res + ix + 1, w11)
}

pub struct CausticFrameStats {
  lightmap : Array[Double]
  photons_cast : Int
  photons_hit : Int
  tir_events : Int
  total_energy : Double
}

pub fn render_caustic_frame(
  tris : Array[WaterTri],
  lightmap_res : Int,
  sun_dir : Vec3,
  bands : Array[SpectralBand],
) -> CausticFrameStats {
  let lightmap = Array::make(lightmap_res * lightmap_res * 3, 0.0)
  let mut photons_cast = 0
  let mut photons_hit = 0
  let mut tir_events = 0

  // Stratified barycentric photon samples inside each water mesh triangle
  let bary_samples = [
    (0.50, 0.25, 0.25),
    (0.25, 0.50, 0.25),
    (0.25, 0.25, 0.50),
  ]

  for tri in tris {
    let sub_flux = tri.area * 22.0 / bary_samples.length().to_double()
    for b in bary_samples {
      let (w0, w1, w2) = b
      let pos = tri.v0.scale(w0).add(tri.v1.scale(w1)).add(tri.v2.scale(w2))
      let nrm = tri.n0.scale(w0).add(tri.n1.scale(w1)).add(tri.n2.scale(w2)).norm()

      for band in bands {
        photons_cast = photons_cast + 1
        let refr_res = try {
          Some(refract_ray(sun_dir, nrm, 1.0 / band.ior))
        } catch {
          TotalInternalReflection => {
            tir_events = tir_events + 1
            None
          }
        }
        match refr_res {
          Some(rd) => {
            // Fresnel transmittance (Schlick)
            let cos_t = (-sun_dir.dot(nrm)).abs()
            let r0 = (1.0 - band.ior) / (1.0 + band.ior)
            let r0_sq = r0 * r0
            let omc = 1.0 - cos_t
            let fresnel_r = r0_sq + (1.0 - r0_sq) * omc * omc * omc * omc * omc
            let trans = 1.0 - fresnel_r

            match intersect_seabed(pos, rd, 0.15, 0.15, 0) {
              Some((hit_p, dist)) => {
                photons_hit = photons_hit + 1
                // Beer-Lambert spectral attenuation through water column
                let beer = @math.exp(-band.absorption * dist)
                let energy = sub_flux * trans * beer
                splat_bilinear(
                  lightmap,
                  lightmap_res,
                  hit_p.x,
                  hit_p.z,
                  energy * band.rgb_weight.x,
                  energy * band.rgb_weight.y,
                  energy * band.rgb_weight.z,
                )
              }
              None => ()
            }
          }
          None => ()
        }
      }
    }
  }

  let mut total_energy = 0.0
  for v in lightmap {
    total_energy = total_energy + v
  }
  { lightmap, photons_cast, photons_hit, tir_events, total_energy }
}
