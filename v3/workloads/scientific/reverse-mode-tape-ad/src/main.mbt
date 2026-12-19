///| Benchmark entrypoint for Wengert Tape Reverse-Mode Autodiff Engine.

fn fnv64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn quant_f64(x : Double, scale : Double) -> UInt64 {
  (x * scale).to_int64().reinterpret_as_uint64()
}

pub fn benchmark() -> UInt64 {
  let tape = Tape::new()
  let mut h = 14695981039346656037UL

  // 1. Central finite-difference verification of all Wengert tape opcodes
  if !verify_tape_gradients(tape) {
    return 0xDEAD0001UL
  }

  // 2. 12-D Rosenbrock Adam optimization
  let (r_init, r_final, r_params) = run_rosenbrock_opt(tape)
  if r_final >= r_init * 0.1 {
    return 0xDEAD0002UL
  }
  h = fnv64(h, quant_f64(r_init, 1000.0))
  h = fnv64(h, quant_f64(r_final, 100000.0))
  for i = 0; i < r_params.length(); i = i + 1 {
    h = fnv64(h, quant_f64(r_params[i], 100000.0))
  }

  // 3. Differentiable RK4 ODE parameter fitting (damped harmonic oscillator)
  let (ode_init, ode_final, omega_fit, zeta_fit) = run_ode_fitting(tape)
  if ode_final >= ode_init * 0.1 {
    return 0xDEAD0003UL
  }
  h = fnv64(h, quant_f64(ode_init, 10000.0))
  h = fnv64(h, quant_f64(ode_final, 1000000.0))
  h = fnv64(h, quant_f64(omega_fit, 100000.0))
  h = fnv64(h, quant_f64(zeta_fit, 100000.0))

  // 4. 2-Layer MLP training on nonlinear ring classification
  let (mlp_init, mlp_final, max_nodes) = run_mlp_training(tape)
  if mlp_final >= mlp_init * 0.25 {
    return 0xDEAD0004UL
  }
  h = fnv64(h, quant_f64(mlp_init, 10000.0))
  h = fnv64(h, quant_f64(mlp_final, 100000.0))
  h = fnv64(h, max_nodes.to_uint64())

  h
}
