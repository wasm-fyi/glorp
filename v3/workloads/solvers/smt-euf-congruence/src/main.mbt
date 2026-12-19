// Benchmark Entrypoint: Proof-Producing EUF Congruence Closure

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 31)
}

/// 1. Deep congruence diamond + curried function chain with push/pop and proof checking
fn run_diamond_and_push_pop(h_in : UInt64) -> UInt64 {
  let mut h = h_in
  let s = EufSolver::new()
  let eqs : Array[(Int, Int)] = Array::new()

  let sym_f = 1
  let sym_g = 2
  let sym_h = 3

  // Create 24 constants x0..x23
  let xs = Array::new()
  for i = 0; i < 24; i = i + 1 {
    xs.push(s.mk_const(100 + i))
  }

  // Build nested applications f(g(x_i, x_{i+1}), h(x_{i+2}))
  let fg = Array::new()
  let ffg = Array::new()
  for i = 0; i < 16; i = i + 1 {
    let g_term = s.mk_call2(sym_g, xs[i], xs[(i + 1) % 24])
    let h_term = s.mk_call1(sym_h, xs[(i + 2) % 24])
    let f_term = s.mk_call2(sym_f, g_term, h_term)
    fg.push(f_term)
    ffg.push(s.mk_call2(sym_f, f_term, g_term))
  }

  // Base equalities: merge x0==x1, x1==x2, x2==x3, x3==x4 (so fg[0] == fg[1]?)
  // Specifically: merge xs[0]==xs[4], xs[1]==xs[5], xs[2]==xs[6] -> forces fg[0] == fg[4] and ffg[0] == ffg[4]!
  let assert_eq = fn(a : Int, b : Int) -> Int {
    let id = eqs.length()
    eqs.push((a, b))
    s.merge(a, b, id)
    id
  }

  let _ = assert_eq(xs[0], xs[4])
  let _ = assert_eq(xs[1], xs[5])
  let _ = assert_eq(xs[2], xs[6])
  if s.find(fg[0]) != s.find(fg[4]) || s.find(ffg[0]) != s.find(ffg[4]) {
    abort("congruence closure missed fg[0]==fg[4]")
  }

  let proof1 = s.explain(ffg[0], ffg[4])
  if !verify_proof(200, s.terms, eqs, proof1, ffg[0], ffg[4]) {
    abort("proof1 failed verification")
  }
  h = mix64(h, proof1.length().to_uint64())

  // Incremental push/pop exploration with cascading congruences
  s.push()
  let _ = assert_eq(xs[4], xs[8])
  let _ = assert_eq(xs[5], xs[9])
  let _ = assert_eq(xs[6], xs[10])
  if s.find(ffg[0]) != s.find(ffg[8]) {
    abort("nested congruence failed")
  }
  let proof2 = s.explain(ffg[0], ffg[8])
  if !verify_proof(200, s.terms, eqs, proof2, ffg[0], ffg[8]) {
    abort("proof2 failed verification")
  }
  h = mix64(h, proof2.length().to_uint64())

  // Push deeper level & trigger conflict explanation
  s.push()
  let _ = assert_eq(ffg[8], xs[20])
  let _ = assert_eq(xs[20], ffg[12])
  if s.find(ffg[0]) != s.find(ffg[12]) {
    abort("transitive proof chain failed")
  }
  let proof3 = s.explain(ffg[0], ffg[12])
  if !verify_proof(200, s.terms, eqs, proof3, ffg[0], ffg[12]) {
    abort("proof3 failed verification")
  }
  h = mix64(h, proof3.length().to_uint64())

  // Pop deepest level: ffg[0] != ffg[12] must hold again!
  s.pop()
  if s.find(ffg[0]) == s.find(ffg[12]) {
    abort("pop failed to undo ffg[0]==ffg[12]")
  }
  if s.find(ffg[0]) != s.find(ffg[8]) {
    abort("pop undid too much")
  }

  // Pop middle level: ffg[0] != ffg[8] must hold, while ffg[0] == ffg[4] remains!
  s.pop()
  if s.find(ffg[0]) == s.find(ffg[8]) {
    abort("second pop failed to undo ffg[0]==ffg[8]")
  }
  if s.find(ffg[0]) != s.find(ffg[4]) {
    abort("second pop undid base level")
  }

  h = mix64(h, s.merges_count.to_uint64())
  h = mix64(h, s.cong_merges.to_uint64())
  h
}

/// 2. Burch-Dill style pipelined ALU / register-file equivalence verification in EUF
fn run_burch_dill_pipeline(h_in : UInt64) -> UInt64 {
  let mut h = h_in
  let s = EufSolver::new()
  let eqs : Array[(Int, Int)] = Array::new()

  let sym_alu = 10
  let sym_read = 11
  let sym_write = 12
  let sym_mux = 13

  let rf0 = s.mk_const(200)
  let r_src1 = s.mk_const(201)
  let r_src2 = s.mk_const(202)
  let r_dst = s.mk_const(203)
  let stall = s.mk_const(204)
  let fwd_en = s.mk_const(205)
  let t_true = s.mk_const(206)

  // Specification (ISA) vs Pipelined implementation with forwarding mux
  let v1 = s.mk_call2(sym_read, rf0, r_src1)
  let v2 = s.mk_call2(sym_read, rf0, r_src2)
  let isa_res = s.mk_call2(sym_alu, v1, v2)
  let isa_rf1 = s.mk_call3(sym_write, rf0, r_dst, isa_res)

  // Pipelined stage with bypass mux
  let pipe_v1 = s.mk_call3(sym_mux, fwd_en, v1, v2)
  let pipe_res = s.mk_call2(sym_alu, pipe_v1, v2)
  let pipe_rf1 = s.mk_call3(sym_write, rf0, r_dst, pipe_res)

  // Case split with push/pop: under fwd_en == t_true and mux(t_true, a, b) == a
  s.push()
  let e0 = eqs.length()
  eqs.push((fwd_en, t_true))
  s.merge(fwd_en, t_true, e0)

  let mux_inst = s.mk_call3(sym_mux, t_true, v1, v2)
  let e1 = eqs.length()
  eqs.push((mux_inst, v1))
  s.merge(mux_inst, v1, e1)

  if s.find(isa_rf1) != s.find(pipe_rf1) {
    abort("pipeline equivalence proof failed")
  }
  let p = s.explain(isa_rf1, pipe_rf1)
  if !verify_proof(300, s.terms, eqs, p, isa_rf1, pipe_rf1) {
    abort("pipeline proof verification failed")
  }
  h = mix64(h, p.length().to_uint64())
  s.pop()

  // Ensure stall remains independent
  if s.find(stall) == s.find(t_true) {
    abort("unexpected merge")
  }

  // Run multi-round randomized congruence chains with push/pop
  let mut rng : UInt64 = 0x9E3779B97F4A7C15UL
  let nodes = Array::new()
  for i = 0; i < 40; i = i + 1 {
    nodes.push(s.mk_const(500 + i))
  }
  let apps = Array::new()
  for i = 0; i < 60; i = i + 1 {
    rng = rng * 6364136223846793005UL + 1442695040888963407UL
    let a = ((rng >> 32) % 40UL).to_int()
    rng = rng * 6364136223846793005UL + 1442695040888963407UL
    let b = ((rng >> 32) % 40UL).to_int()
    let sym = 20 + (i % 4)
    apps.push(s.mk_call2(sym, nodes[a], nodes[b]))
  }

  for step = 0; step < 30; step = step + 1 {
    s.push()
    for k = 0; k < 4; k = k + 1 {
      rng = rng * 6364136223846793005UL + 1442695040888963407UL
      let u = ((rng >> 32) % 40UL).to_int()
      rng = rng * 6364136223846793005UL + 1442695040888963407UL
      let v = ((rng >> 32) % 40UL).to_int()
      let eid = eqs.length()
      eqs.push((nodes[u], nodes[v]))
      s.merge(nodes[u], nodes[v], eid)
    }
    // Check if any app pairs became congruent and verify their proof!
    for i = 0; i + 1 < apps.length(); i = i + 1 {
      if s.find(apps[i]) == s.find(apps[i + 1]) {
        let pr = s.explain(apps[i], apps[i + 1])
        if !verify_proof(600, s.terms, eqs, pr, apps[i], apps[i + 1]) {
          abort("randomized congruence proof verification failed")
        }
        h = mix64(h, pr.length().to_uint64())
      }
    }
    if step % 2 == 1 {
      s.pop()
    }
  }

  h = mix64(h, s.merges_count.to_uint64())
  h = mix64(h, s.cong_merges.to_uint64())
  h
}

pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 0x5A7E0FC046100001UL
  h = run_diamond_and_push_pop(h)
  h = run_burch_dill_pipeline(h)
  h
}
