// Epic Games Split-Sum 256x256 2D BRDF Integration LUT (DFG scale & bias).

const LUT_SIZE : Int = 256
const LUT_SAMPLES : Int = 16

priv struct BrdfLut {
  size : Int
  scale_a : FixedArray[Double]
  bias_b : FixedArray[Double]
}

fn geometry_schlick_ggx_ibl(ndotv : Double, roughness : Double) -> Double {
  let k = roughness * roughness * 0.5
  ndotv / (ndotv * (1.0 - k) + k + 1.0e-12)
}

fn geometry_smith_ibl(n : Vec3, v : Vec3, l : Vec3, roughness : Double) -> Double {
  let ndotv = n.dot(v).max(0.0)
  let ndotl = n.dot(l).max(0.0)
  geometry_schlick_ggx_ibl(ndotv, roughness) *
  geometry_schlick_ggx_ibl(ndotl, roughness)
}

fn integrate_brdf_sample(ndotv : Double, roughness : Double) -> (Double, Double) {
  let v = Vec3::new((1.0 - ndotv * ndotv).max(0.0).sqrt(), 0.0, ndotv)
  let n = Vec3::new(0.0, 0.0, 1.0)
  let eff_r = if roughness < 0.02 { 0.02 } else { roughness }

  let mut a = 0.0
  let mut b = 0.0
  for i = 0; i < LUT_SAMPLES; i = i + 1 {
    let (xi_x, xi_y) = hammersley(i, LUT_SAMPLES)
    let h = importance_sample_ggx(xi_x, xi_y, n, eff_r)
    let l = h.scale(2.0 * v.dot(h)).add(v.scale(-1.0)).norm()

    let ndotl = l.z.max(0.0)
    let ndoth = h.z.max(0.0)
    let vdoth = v.dot(h).max(0.0)

    if ndotl > 0.0 {
      let g = geometry_smith_ibl(n, v, l, eff_r)
      let g_vis = g * vdoth / (ndoth * ndotv + 1.0e-6)
      let one_minus_v = 1.0 - vdoth
      let fc = one_minus_v * one_minus_v * one_minus_v * one_minus_v * one_minus_v
      a = a + (1.0 - fc) * g_vis
      b = b + fc * g_vis
    }
  }

  let inv = 1.0 / LUT_SAMPLES.to_double()
  (a * inv, b * inv)
}

fn build_brdf_lut() -> BrdfLut {
  let total = LUT_SIZE * LUT_SIZE
  let scale_a = FixedArray::make(total, 0.0)
  let bias_b = FixedArray::make(total, 0.0)
  let inv = 1.0 / LUT_SIZE.to_double()

  for y = 0; y < LUT_SIZE; y = y + 1 {
    let roughness = (y.to_double() + 0.5) * inv
    for x = 0; x < LUT_SIZE; x = x + 1 {
      let ndotv = ((x.to_double() + 0.5) * inv).max(0.004)
      let (a, b) = integrate_brdf_sample(ndotv, roughness)
      let idx = y * LUT_SIZE + x
      scale_a[idx] = a
      bias_b[idx] = b
    }
  }

  { size: LUT_SIZE, scale_a, bias_b }
}

fn BrdfLut::sample(self : BrdfLut, ndotv : Double, roughness : Double) -> (Double, Double) {
  let s = self.size
  let fx = clamp_d(ndotv * s.to_double() - 0.5, 0.0, (s - 1).to_double())
  let fy = clamp_d(roughness * s.to_double() - 0.5, 0.0, (s - 1).to_double())
  let x0 = fx.floor().to_int()
  let y0 = fy.floor().to_int()
  let x1 = if x0 + 1 < s { x0 + 1 } else { s - 1 }
  let y1 = if y0 + 1 < s { y0 + 1 } else { s - 1 }
  let tx = fx - x0.to_double()
  let ty = fy - y0.to_double()

  let w00 = (1.0 - tx) * (1.0 - ty)
  let w10 = tx * (1.0 - ty)
  let w01 = (1.0 - tx) * ty
  let w11 = tx * ty

  let i00 = y0 * s + x0
  let i10 = y0 * s + x1
  let i01 = y1 * s + x0
  let i11 = y1 * s + x1

  let a = self.scale_a[i00] * w00 + self.scale_a[i10] * w10 +
          self.scale_a[i01] * w01 + self.scale_a[i11] * w11
  let b = self.bias_b[i00] * w00 + self.bias_b[i10] * w10 +
          self.bias_b[i01] * w01 + self.bias_b[i11] * w11
  (a, b)
}
