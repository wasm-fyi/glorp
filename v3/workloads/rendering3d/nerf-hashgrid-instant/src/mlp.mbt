/// Tiny Instant-NGP Density MLP (32 -> 24 -> 16) + Color MLP (32 -> 24 -> 3)
/// with f16-quantized weights and Adam gradient updates.

pub struct MlpLayer {
  in_dim : Int
  out_dim : Int
  w_f32 : Array[Double]
  w_f16 : Array[Int]
  b : Array[Double]
  m : Array[Double]
  v : Array[Double]
}

pub fn MlpLayer::new(in_dim : Int, out_dim : Int, rng : Pcg32) -> MlpLayer {
  let n = in_dim * out_dim
  let w_f32 = Array::make(n, 0.0)
  let w_f16 = Array::make(n, 0)
  let b = Array::make(out_dim, 0.0)
  let m = Array::make(n, 0.0)
  let v = Array::make(n, 0.0)
  let scale = (2.0 / in_dim.to_double()).sqrt()
  for i = 0; i < n; i = i + 1 {
    let w = (rng.next_f64() * 2.0 - 1.0) * scale
    w_f32[i] = w
    w_f16[i] = quantize_f16(w)
  }
  { in_dim, out_dim, w_f32, w_f16, b, m, v }
}

pub fn MlpLayer::forward(
  self : MlpLayer,
  inp : Array[Double],
  out : Array[Double],
  relu_act : Bool,
  use_f16 : Bool,
) -> Unit {
  for o = 0; o < self.out_dim; o = o + 1 {
    let mut sum = self.b[o]
    let row = o * self.in_dim
    for i = 0; i < self.in_dim; i = i + 1 {
      let w = if use_f16 {
        dequantize_f16(self.w_f16[row + i])
      } else {
        self.w_f32[row + i]
      }
      sum = sum + w * inp[i]
    }
    out[o] = if relu_act { max_d(0.0, sum) } else { sum }
  }
}

pub struct NerfMlp {
  d_l1 : MlpLayer // 32 -> 24
  d_l2 : MlpLayer // 24 -> 16 (raw[0] = log-density, raw[1..15] = geo feat)
  c_l1 : MlpLayer // 32 -> 24 (16 geo + 16 SH)
  c_l2 : MlpLayer // 24 -> 3 (RGB logits)
  mut evals : Int
}

pub fn NerfMlp::new(rng : Pcg32) -> NerfMlp {
  {
    d_l1: MlpLayer::new(32, 24, rng),
    d_l2: MlpLayer::new(24, 16, rng),
    c_l1: MlpLayer::new(32, 24, rng),
    c_l2: MlpLayer::new(24, 3, rng),
    evals: 0,
  }
}

pub fn NerfMlp::eval_density(
  self : NerfMlp,
  enc : Array[Double],
  geo_out : Array[Double],
  use_f16 : Bool,
) -> Double {
  let h = Array::make(24, 0.0)
  self.d_l1.forward(enc, h, true, use_f16)
  self.d_l2.forward(h, geo_out, false, use_f16)
  self.evals = self.evals + 1
  exp_d(clamp_d(geo_out[0], -5.0, 4.5))
}

pub fn NerfMlp::eval_color(
  self : NerfMlp,
  geo : Array[Double],
  sh : Array[Double],
  use_f16 : Bool,
) -> Vec3 {
  let cin = Array::make(32, 0.0)
  for i = 0; i < 16; i = i + 1 {
    cin[i] = geo[i]
    cin[16 + i] = sh[i]
  }
  let h = Array::make(24, 0.0)
  let rgb = Array::make(3, 0.0)
  self.c_l1.forward(cin, h, true, use_f16)
  self.c_l2.forward(h, rgb, false, use_f16)
  self.evals = self.evals + 1
  Vec3::new(sigmoid(rgb[0]), sigmoid(rgb[1]), sigmoid(rgb[2]))
}

fn update_layer(
  layer : MlpLayer,
  inp : Array[Double],
  grad_out : Array[Double],
  grad_in : Array[Double],
  lr : Double,
  step_t : Int,
) -> Unit {
  for i = 0; i < layer.in_dim; i = i + 1 {
    grad_in[i] = 0.0
  }
  let beta1 = 0.9
  let beta2 = 0.99
  let b1_corr = 1.0 - @math.pow(beta1, step_t.to_double())
  let b2_corr = 1.0 - @math.pow(beta2, step_t.to_double())

  for o = 0; o < layer.out_dim; o = o + 1 {
    let go = grad_out[o]
    let row = o * layer.in_dim
    layer.b[o] = clamp_d(layer.b[o] - lr * go * 0.25, -4.0, 4.0)
    for i = 0; i < layer.in_dim; i = i + 1 {
      let w = layer.w_f32[row + i]
      grad_in[i] = grad_in[i] + w * go
      let gw = go * inp[i]
      let idx = row + i
      layer.m[idx] = beta1 * layer.m[idx] + (1.0 - beta1) * gw
      layer.v[idx] = beta2 * layer.v[idx] + (1.0 - beta2) * gw * gw
      let mh = layer.m[idx] / b1_corr
      let vh = layer.v[idx] / b2_corr
      let nw = clamp_d(w - lr * mh / (vh.sqrt() + 1.0e-8), -4.0, 4.0)
      layer.w_f32[idx] = nw
      layer.w_f16[idx] = quantize_f16(nw)
    }
  }
}

/// One end-to-end training step on a supervised (pos, dir) -> (gt_sigma, gt_rgb) sample.
pub fn train_sample(
  grid : HashGrid,
  mlp : NerfMlp,
  p01 : Vec3,
  dir : Vec3,
  gt_sigma : Double,
  gt_rgb : Vec3,
  lr : Double,
  step_t : Int,
) -> Double {
  let enc = Array::make(32, 0.0)
  grid.encode(p01, enc, false)
  let sh = Array::make(16, 0.0)
  encode_sh_dir(dir, sh)

  let dh = Array::make(24, 0.0)
  mlp.d_l1.forward(enc, dh, true, false)
  let geo = Array::make(16, 0.0)
  mlp.d_l2.forward(dh, geo, false, false)

  let pred_sigma = exp_d(clamp_d(geo[0], -5.0, 4.5))
  let cin = Array::make(32, 0.0)
  for i = 0; i < 16; i = i + 1 {
    cin[i] = geo[i]
    cin[16 + i] = sh[i]
  }
  let ch = Array::make(24, 0.0)
  mlp.c_l1.forward(cin, ch, true, false)
  let rgb_logit = Array::make(3, 0.0)
  mlp.c_l2.forward(ch, rgb_logit, false, false)
  let pred_r = sigmoid(rgb_logit[0])
  let pred_g = sigmoid(rgb_logit[1])
  let pred_b = sigmoid(rgb_logit[2])

  let er = pred_r - gt_rgb.x
  let eg = pred_g - gt_rgb.y
  let eb = pred_b - gt_rgb.z
  let es = pred_sigma - gt_sigma
  let loss = 0.5 * (er * er + eg * eg + eb * eb) + 0.1 * es * es

  let g_rgb_logit = Array::make(3, 0.0)
  g_rgb_logit[0] = er * pred_r * (1.0 - pred_r)
  g_rgb_logit[1] = eg * pred_g * (1.0 - pred_g)
  g_rgb_logit[2] = eb * pred_b * (1.0 - pred_b)

  let g_ch = Array::make(24, 0.0)
  update_layer(mlp.c_l2, ch, g_rgb_logit, g_ch, lr, step_t)
  for i = 0; i < 24; i = i + 1 {
    if ch[i] <= 0.0 { g_ch[i] = 0.0 }
  }
  let g_cin = Array::make(32, 0.0)
  update_layer(mlp.c_l1, cin, g_ch, g_cin, lr, step_t)

  let g_geo = Array::make(16, 0.0)
  for i = 0; i < 16; i = i + 1 {
    g_geo[i] = g_cin[i]
  }
  g_geo[0] = g_geo[0] + 0.2 * es * min_d(pred_sigma, 10.0)

  let g_dh = Array::make(24, 0.0)
  update_layer(mlp.d_l2, dh, g_geo, g_dh, lr, step_t)
  for i = 0; i < 24; i = i + 1 {
    if dh[i] <= 0.0 { g_dh[i] = 0.0 }
  }
  let g_enc = Array::make(32, 0.0)
  update_layer(mlp.d_l1, enc, g_dh, g_enc, lr, step_t)
  grid.backprop_and_step(p01, g_enc, lr * 2.0, step_t)
  loss
}
