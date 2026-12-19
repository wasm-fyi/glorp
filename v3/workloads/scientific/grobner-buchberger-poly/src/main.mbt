// Exported Benchmark Entrypoint: Buchberger Reduced Groebner Basis Engine over GF(p)

fn fnv64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn hash_poly(h0 : UInt64, poly : Poly) -> UInt64 {
  let mut h = fnv64(h0, poly.terms.length().to_uint64())
  for i = 0; i < poly.terms.length(); i = i + 1 {
    let t = poly.terms[i]
    h = fnv64(h, t.coeff.to_uint64())
    h = fnv64(h, t.mono.deg.to_uint64())
    for v = 0; v < t.mono.exps.length(); v = v + 1 {
      h = fnv64(h, t.mono.exps[v].to_uint64())
    }
  }
  h
}

fn run_ideal_case(case_idx : Int, ic : IdealCase, seed_h : UInt64) -> UInt64 {
  let (gb, stats) = buchberger_groebner(ic.ring, ic.gens)
  let err = verify_reduced_groebner(ic.ring, ic.gens, gb)
  if err != 0 {
    return 0xDEAD0000UL | (case_idx.to_uint64() << 8) | err.to_uint64()
  }

  let inv = compute_quotient_invariants(ic.ring, gb, 5)
  if inv.is_zero_dim != ic.expected_zero_dim {
    return 0xDEAD1000UL | case_idx.to_uint64()
  }
  if ic.expected_quot_dim >= 0 && inv.std_monomial_count != ic.expected_quot_dim {
    return 0xDEAD2000UL | (case_idx.to_uint64() << 8) | inv.std_monomial_count.to_uint64()
  }

  // Fold canonical reduced basis, Hilbert series, companion traces & Gebauer-Moller telemetry
  let mut h = fnv64(seed_h, gb.length().to_uint64())
  for i = 0; i < gb.length(); i = i + 1 {
    h = hash_poly(h, gb[i])
  }
  h = fnv64(h, inv.std_monomial_count.to_uint64())
  for d = 0; d < inv.hilbert_by_deg.length(); d = d + 1 {
    h = fnv64(h, inv.hilbert_by_deg[d].to_uint64())
  }
  h = fnv64(h, inv.trace_m0.to_uint64())
  h = fnv64(h, inv.trace_m0_sq.to_uint64())
  h = fnv64(h, stats.pairs_considered.to_uint64())
  h = fnv64(h, stats.pruned_product.to_uint64())
  h = fnv64(h, stats.pruned_chain_old.to_uint64())
  h = fnv64(h, stats.pruned_chain_new.to_uint64())
  h = fnv64(h, stats.zero_reductions.to_uint64())
  h = fnv64(h, stats.nonzero_reductions.to_uint64())
  h
}

pub fn benchmark() -> UInt64 {
  let cases : Array[IdealCase] = [
    // 1. Cyclic-4 over GF(32003) in GrevLex and GrLex
    build_cyclic4(32003, GrevLex),
    build_cyclic4(65521, GrLex),
    // 2. Katsura-4 (5 vars, dim R/I = 16) over GF(32003) and GF(1000003)
    build_katsura(4, 32003, GrevLex),
    build_katsura(4, 1000003, GrevLex),
    // 3. Katsura-5 (6 vars, dim R/I = 32) over GF(32003)
    build_katsura(5, 32003, GrevLex),
    // 4. Noonburg Noon-3 (dim R/I = 21) over GF(65521) in GrevLex
    build_noon3(65521, GrevLex),
    // 5. Morgan Eco-5 (5 vars, dim R/I = 8) over GF(32003) in GrevLex and GrLex
    build_eco5(32003, GrevLex),
    build_eco5(65521, GrLex),
    // 6. Rational Space Curve Implicitization in Lex elimination order & GrevLex
    build_implicit_curve(1000003, Lex),
    build_implicit_curve(1000003, GrevLex),
    // 7. Chemical Equilibrium 4-var system (dim R/I = 12) over GF(32003)
    build_chem_eq4(32003, GrevLex),
    // 8. Nonlinear 4-bar Kinematics system over GF(65521)
    build_kinematics4(65521),
  ]

  let mut h = 0xcbf29ce484222325UL
  for i = 0; i < cases.length(); i = i + 1 {
    let r = run_ideal_case(i, cases[i], h)
    if (r & 0xFFFF0000UL) == 0xDEAD0000UL && (r >> 32) == 0UL {
      return r
    }
    h = r
  }
  h
}
