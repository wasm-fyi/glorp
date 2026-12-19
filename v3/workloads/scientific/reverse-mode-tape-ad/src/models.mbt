///| Differentiable scientific computing workloads built on the Wengert tape.

pub struct AdamState {
  m : Array[Double]
  v : Array[Double]
  mut step : Int
}

pub fn AdamState::new(n : Int) -> AdamState {
  { m: Array::make(n, 0.0), v: Array::make(n, 0.0), step: 0 }
}

pub fn AdamState::update(
  self : AdamState,
  params : Array[Double],
  grads : Array[Double],
  lr : Double,
) -> Unit {
  self.step = self.step + 1
  let b1 = 0.9
  let b2 = 0.999
  let eps = 1.0e-8
  let mut b1t = 1.0
  let mut b2t = 1.0
  for _k = 0; _k < self.step; _k = _k + 1 {
    b1t = b1t * b1
    b2t = b2t * b2
  }
  let bc1 = 1.0 - b1t
  let bc2 = 1.0 - b2t
  for i = 0; i < params.length(); i = i + 1 {
    let g = grads[i]
    self.m[i] = b1 * self.m[i] + (1.0 - b1) * g
    self.v[i] = b2 * self.v[i] + (1.0 - b2) * g * g
    let m_hat = self.m[i] / bc1
    let v_hat = self.v[i] / bc2
    params[i] = params[i] - lr * m_hat / (v_hat.sqrt() + eps)
  }
}

///| 1. Coupled multi-op expression for exact central finite-difference verification
fn eval_coupled_expr(t : Tape, x : Array[Double]) -> (Int, Array[Int]) {
  t.clear()
  let vx = Array::makei(x.length(), fn(i) { t.leaf(x[i]) })
  let c1 = t.leaf(1.5)
  let c2 = t.leaf(0.75)

  let s0 = t.sin(vx[0])
  let c0 = t.cos(vx[1])
  let p0 = t.mul(s0, t.exp(t.mul(c2, vx[2])))
  let d0 = t.div(t.add(p0, c1), t.add(t.sqr(c0), c1))
  let r0 = t.tanh(t.ln(t.add(t.sqrt(t.add(t.sqr(vx[0]), c1)), c2)))
  let sg = t.sigmoid(t.sub(vx[1], vx[2]))
  let out = t.add(t.mul(d0, r0), t.sqr(sg))
  (out, vx)
}

pub fn verify_tape_gradients(t : Tape) -> Bool {
  let x = [0.85, -0.42, 0.63]
  let (root, vx) = eval_coupled_expr(t, x)
  t.backward(root)
  let ad_grads = Array::makei(3, fn(i) { t.adj[vx[i]] })

  let h = 1.0e-6
  for i = 0; i < 3; i = i + 1 {
    let xp = x.copy()
    xp[i] = xp[i] + h
    let (rp, _) = eval_coupled_expr(t, xp)
    let fp = t.val[rp]

    let xm = x.copy()
    xm[i] = xm[i] - h
    let (rm, _) = eval_coupled_expr(t, xm)
    let fm = t.val[rm]

    let fd = (fp - fm) / (2.0 * h)
    let diff = ad_grads[i] - fd
    let adiff = if diff < 0.0 { -diff } else { diff }
    if adiff > 1.0e-5 {
      return false
    }
  }
  true
}

///| 2. 12-D Extended Rosenbrock minimization via Adam + Wengert tape
pub fn run_rosenbrock_opt(t : Tape) -> (Double, Double, Array[Double]) {
  let dim = 12
  let params = Array::makei(dim, fn(i) {
    if (i & 1) == 0 { -0.8 } else { 1.4 }
  })
  let adam = AdamState::new(dim)
  let grads = Array::make(dim, 0.0)
  let mut init_loss = 0.0
  let mut final_loss = 0.0

  for iter = 0; iter < 150; iter = iter + 1 {
    t.clear()
    let v = Array::makei(dim, fn(i) { t.leaf(params[i]) })
    let one = t.leaf(1.0)
    let hundred = t.leaf(100.0)
    let mut loss = t.leaf(0.0)
    let mut i = 0
    while i + 1 < dim {
      let x_even = v[i]
      let x_odd = v[i + 1]
      let t1 = t.sub(x_odd, t.sqr(x_even))
      let t2 = t.sub(one, x_even)
      let term = t.add(t.mul(hundred, t.sqr(t1)), t.sqr(t2))
      loss = t.add(loss, term)
      i = i + 2
    }
    t.backward(loss)
    if iter == 0 {
      init_loss = t.val[loss]
    }
    final_loss = t.val[loss]
    for j = 0; j < dim; j = j + 1 {
      grads[j] = t.adj[v[j]]
    }
    adam.update(params, grads, 0.05)
  }
  (init_loss, final_loss, params)
}

///| 3. Differentiable RK4 Damped Harmonic Oscillator ODE Parameter Fitting
///|    d^2x/dt^2 + 2*zeta*omega*(dx/dt) + omega^2 * x = 0
fn rk4_oscillator_step(
  t : Tape,
  x : Int,
  v : Int,
  omega : Int,
  zeta : Int,
  dt : Double,
) -> (Int, Int) {
  let c_dt = t.leaf(dt)
  let c_half = t.leaf(0.5 * dt)
  let c_sixth = t.leaf(dt / 6.0)
  let c_two = t.leaf(2.0)
  let w2 = t.sqr(omega)
  let two_zw = t.mul(c_two, t.mul(zeta, omega))

  // k1
  let k1x = v
  let k1v = t.neg(t.add(t.mul(two_zw, v), t.mul(w2, x)))

  // k2
  let x2 = t.add(x, t.mul(c_half, k1x))
  let v2 = t.add(v, t.mul(c_half, k1v))
  let k2x = v2
  let k2v = t.neg(t.add(t.mul(two_zw, v2), t.mul(w2, x2)))

  // k3
  let x3 = t.add(x, t.mul(c_half, k2x))
  let v3 = t.add(v, t.mul(c_half, k2v))
  let k3x = v3
  let k3v = t.neg(t.add(t.mul(two_zw, v3), t.mul(w2, x3)))

  // k4
  let x4 = t.add(x, t.mul(c_dt, k3x))
  let v4 = t.add(v, t.mul(c_dt, k3v))
  let k4x = v4
  let k4v = t.neg(t.add(t.mul(two_zw, v4), t.mul(w2, x4)))

  let sum_kx = t.add(t.add(k1x, t.mul(c_two, t.add(k2x, k3x))), k4x)
  let sum_kv = t.add(t.add(k1v, t.mul(c_two, t.add(k2v, k3v))), k4v)
  (t.add(x, t.mul(c_sixth, sum_kx)), t.add(v, t.mul(c_sixth, sum_kv)))
}

pub fn run_ode_fitting(t : Tape) -> (Double, Double, Double, Double) {
  let n_steps = 20
  let dt = 0.08
  // Generate target trajectory with true (omega=3.2, zeta=0.18)
  let target_x = Array::make(n_steps, 0.0)
  t.clear()
  let mut tx = t.leaf(1.0)
  let mut tv = t.leaf(0.0)
  let tw = t.leaf(3.2)
  let tz = t.leaf(0.18)
  for s = 0; s < n_steps; s = s + 1 {
    let (nx, nv) = rk4_oscillator_step(t, tx, tv, tw, tz, dt)
    tx = nx
    tv = nv
    target_x[s] = t.val[tx]
  }

  // Fit starting from wrong guess (omega=2.1, zeta=0.45) via Adam over tape adjoints
  let params = [2.1, 0.45]
  let adam = AdamState::new(2)
  let grads = [0.0, 0.0]
  let mut init_loss = 0.0
  let mut final_loss = 0.0

  for iter = 0; iter < 60; iter = iter + 1 {
    t.clear()
    let omega = t.leaf(params[0])
    let zeta = t.leaf(params[1])
    let mut x = t.leaf(1.0)
    let mut v = t.leaf(0.0)
    let mut loss = t.leaf(0.0)
    for s = 0; s < n_steps; s = s + 1 {
      let (nx, nv) = rk4_oscillator_step(t, x, v, omega, zeta, dt)
      x = nx
      v = nv
      let obs = t.leaf(target_x[s])
      loss = t.add(loss, t.sqr(t.sub(x, obs)))
    }
    t.backward(loss)
    if iter == 0 {
      init_loss = t.val[loss]
    }
    final_loss = t.val[loss]
    grads[0] = t.adj[omega]
    grads[1] = t.adj[zeta]
    adam.update(params, grads, 0.06)
  }

  (init_loss, final_loss, params[0], params[1])
}

///| 4. 2-Layer MLP (2 -> 6 -> 1) Binary Classification on Non-Linear Ring Data
pub fn run_mlp_training(t : Tape) -> (Double, Double, Int) {
  // 2*6 + 6 + 6*1 + 1 = 25 parameters
  let n_params = 25
  let params = Array::makei(n_params, fn(i) {
    let s = ((i * 37 + 13) % 29) - 14
    s.to_double() * 0.08
  })
  let adam = AdamState::new(n_params)
  let grads = Array::make(n_params, 0.0)

  // 16 training points: inner ring (label=1) vs outer ring (label=0)
  let xs : Array[(Double, Double, Double)] = []
  let two_pi = 2.0 * @math.PI
  for k = 0; k < 8; k = k + 1 {
    let ang = two_pi * k.to_double() / 8.0
    xs.push((0.45 * @math.cos(ang), 0.45 * @math.sin(ang), 1.0))
    xs.push((1.15 * @math.cos(ang + 0.2), 1.15 * @math.sin(ang + 0.2), 0.0))
  }

  let mut init_loss = 0.0
  let mut final_loss = 0.0
  let mut tape_max_nodes = 0

  for epoch = 0; epoch < 90; epoch = epoch + 1 {
    t.clear()
    let vp = Array::makei(n_params, fn(i) { t.leaf(params[i]) })
    let one = t.leaf(1.0)
    let eps = t.leaf(1.0e-6)
    let l2_reg = t.leaf(0.001)
    let mut loss = t.leaf(0.0)

    for d = 0; d < xs.length(); d = d + 1 {
      let (px, py, label) = xs[d]
      let ix = t.leaf(px)
      let iy = t.leaf(py)
      let yt = t.leaf(label)

      // Hidden layer: 6 tanh units
      let mut logit = vp[24] // output bias
      for h = 0; h < 6; h = h + 1 {
        let w0 = vp[h * 2]
        let w1 = vp[h * 2 + 1]
        let b = vp[12 + h]
        let pre = t.add(t.add(t.mul(w0, ix), t.mul(w1, iy)), b)
        let act = t.tanh(pre)
        logit = t.add(logit, t.mul(vp[18 + h], act))
      }

      let pred = t.sigmoid(logit)
      // Binary cross-entropy: -(y * ln(p + eps) + (1 - y) * ln(1 - p + eps))
      let t_pos = t.mul(yt, t.ln(t.add(pred, eps)))
      let t_neg = t.mul(t.sub(one, yt), t.ln(t.add(t.sub(one, pred), eps)))
      let bce = t.neg(t.add(t_pos, t_neg))
      loss = t.add(loss, bce)
    }

    // Add L2 weight decay
    for i = 0; i < n_params; i = i + 1 {
      loss = t.add(loss, t.mul(l2_reg, t.sqr(vp[i])))
    }

    if t.len() > tape_max_nodes {
      tape_max_nodes = t.len()
    }
    t.backward(loss)
    if epoch == 0 {
      init_loss = t.val[loss]
    }
    final_loss = t.val[loss]
    for i = 0; i < n_params; i = i + 1 {
      grads[i] = t.adj[vp[i]]
    }
    adam.update(params, grads, 0.08)
  }

  (init_loss, final_loss, tape_max_nodes)
}
