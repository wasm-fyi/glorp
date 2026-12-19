// Benchmark Entrypoint: High-Churn Generational WasmGC Term-Rewriting Stress Engine
//
// Alternates nursery-saturating ephemeral allocation bursts (SKIBC combinator
// reductions, De Bruijn lambda beta-reductions, and 4 equational TRS engines)
// with a long-lived sliding tenured generation (`TenuredPool` + TRS memo caches)
// and periodic generational sweeps, folding all normalized structures and
// telemetry into a deterministic UInt64 checksum.

fn run_combinator_wave(
  cases : Array[LambdaCase],
  pool : TenuredPool,
  wave_idx : Int,
  stats : GenStats,
) -> UInt64 {
  let mut h : UInt64 = 0x84222325cbf29ce4UL ^ wave_idx.to_uint64()
  for i = 0; i < cases.length(); i = i + 1 {
    let c = cases[i]
    let parsed = parse_lambda(c.source)
    let comb = compile_to_combinators(parsed, stats)
    let res = eval_church_comb(comb, pool, 60000, stats)
    if res != c.expected_church {
      abort("combinator church numeral mismatch")
    }
    h = mix64(h, res.to_uint64())
    h = mix64(h, hash_comb(comb, 0))
  }
  stats.nursery_sweeps = stats.nursery_sweeps + 1
  h
}

fn run_lambda_wave(
  cases : Array[LambdaCase],
  tenured_terms : @deque.Deque[DbTerm],
  wave_idx : Int,
  stats : GenStats,
) -> UInt64 {
  let mut h : UInt64 = 0x517cc1b727220a95UL ^ wave_idx.to_uint64()
  for i = 0; i < cases.length(); i = i + 1 {
    let c = cases[i]
    let parsed = parse_lambda(c.source)
    let db = compile_to_db(parsed, [], stats)
    let norm = db_normalize(db, 12000, stats)
    let decoded = decode_church_db(norm)
    if decoded != c.expected_church {
      abort("lambda beta-reduction church numeral mismatch")
    }
    // Promote normalized term into bounded old-gen sliding deque
    tenured_terms.push_back(norm)
    while tenured_terms.length() > 32 {
      ignore(tenured_terms.pop_front())
    }
    h = mix64(h, decoded.to_uint64())
    h = mix64(h, hash_db(norm, 0))
  }
  stats.nursery_sweeps = stats.nursery_sweeps + 1
  h
}

fn run_trs_suite(
  engine : TrsEngine,
  exprs : Array[RewriteTerm],
  salt : Int,
  stats : GenStats,
) -> UInt64 {
  let mut h : UInt64 = 0x6a09e667f3bcc908UL ^ salt.to_uint64()
  for i = 0; i < exprs.length(); i = i + 1 {
    let fuel : Ref[Int] = { val: 8000 }
    let norm = engine.normalize(exprs[i], fuel, stats)
    h = mix64(h, hash_trs(norm, 0))
    h = mix64(h, trs_size(norm).to_uint64())
    h = mix64(h, fuel.val.to_uint64())
  }
  h
}

pub fn benchmark() -> UInt64 {
  let stats = GenStats::new()
  let comb_cases = get_combinator_suite()
  let lam_cases = get_lambda_suite()

  // Tenured old-generation structures retained across nursery waves
  let tenured_pool = TenuredPool::new(64)
  let tenured_db : @deque.Deque[DbTerm] = @deque.Deque([], capacity=40)

  // Initialize the 4 Equational TRS engines
  let diff_engine = TrsEngine::new(get_diff_rules(), 96)
  let cnf_engine = TrsEngine::new(get_cnf_rules(), 96)
  let group_engine = TrsEngine::new(get_group_rules(), 96)
  let peano_engine = TrsEngine::new(get_peano_tree_rules(), 96)

  let diff_exprs = get_diff_exprs()
  let cnf_exprs = get_cnf_exprs()
  let group_exprs = get_group_exprs()

  let mut h : UInt64 = 0xcbf29ce484222325UL
  let telemetry = Buffer(capacity=256)

  // Run 8 generational waves: each wave bursts ephemeral allocations across all
  // engines while keeping tenured caches/pools alive across waves.
  for wave = 0; wave < 8; wave = wave + 1 {
    // 1. High-churn SKIBC combinator spine reduction
    h = mix64(h, run_combinator_wave(comb_cases, tenured_pool, wave, stats))

    // 2. Capture-avoiding De Bruijn lambda beta-reduction
    h = mix64(h, run_lambda_wave(lam_cases, tenured_db, wave, stats))

    // 3. Symbolic differentiation + algebraic simplification TRS
    h = mix64(h, run_trs_suite(diff_engine, diff_exprs, wave * 17 + 1, stats))

    // 4. Propositional logic CNF / De Morgan TRS
    h = mix64(h, run_trs_suite(cnf_engine, cnf_exprs, wave * 17 + 2, stats))

    // 5. Free group Knuth-Bendix completion TRS
    h = mix64(h, run_trs_suite(group_engine, group_exprs, wave * 17 + 3, stats))

    // 6. Procedurally synthesized Peano binary tree mirror + right-rotation + sum TRS
    let tree = build_peano_tree(4, wave + 7, stats)
    let mirrored = RFun("tsum", [RFun("mirror", [tree])])
    let fuel : Ref[Int] = { val: 12000 }
    let norm_sum = peano_engine.normalize(mirrored, fuel, stats)
    h = mix64(h, hash_trs(norm_sum, 0))
    h = mix64(h, trs_size(norm_sum).to_uint64())

    // Periodic nursery churn + partial old-gen cache invalidation (forces major GC work)
    if wave % 2 == 1 {
      // Clear half the diff & peano memo caches so subsequent waves re-allocate deeply
      diff_engine.memo.clear()
      diff_engine.memo_ring.clear()
      peano_engine.memo.clear()
      peano_engine.memo_ring.clear()
    }

    telemetry.write_int_le(stats.alloc_nodes)
    telemetry.write_int_le(stats.comb_steps)
    telemetry.write_int_le(stats.beta_steps)
    telemetry.write_int_le(stats.trs_steps)
  }

  // Fold retained tenured generation objects to verify nothing corrupted across sweeps
  for i = 0; i < tenured_db.length(); i = i + 1 {
    h = mix64(h, hash_db(tenured_db[i], 0))
  }
  h = mix64(h, tenured_pool.cache.length().to_uint64())
  h = mix64(h, stats.alloc_nodes.to_uint64())
  h = mix64(h, stats.comb_steps.to_uint64())
  h = mix64(h, stats.beta_steps.to_uint64())
  h = mix64(h, stats.trs_steps.to_uint64())
  h = mix64(h, stats.tenured_hits.to_uint64())

  let bytes = telemetry.to_bytes()
  for i = 0; i < bytes.length(); i = i + 1 {
    h = mix64(h, bytes[i].to_uint64())
  }
  h
}
