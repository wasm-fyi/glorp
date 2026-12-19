// BLS12-381 Optimal Ate Pairing & Cryptographic Protocol Verification Benchmark
// Exercises:
// 1. Standard generator & curve-equation checks on G1 and G2
// 2. Bilinearity & non-degeneracy: e([a]G1, [b]G2) == e([ab]G1, G2) == e(G1, [ab]G2) == e(G1, G2)^{ab}
// 3. BLS12-381 Aggregate Signature batch verification via 4-pair multi-pairing product check
// 4. KZG Polynomial Commitment opening verification via 2-pair multi-pairing equation
// 5. Indirect protocol-stage dispatch table (exercising Wasm 2.0 reference-types funcref calls)

fn fnv1a64_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn hash_fp(h : UInt64, a : Fp) -> UInt64 {
  let c = a.from_mont()
  let mut acc = fnv1a64_u64(h, c.l0)
  acc = fnv1a64_u64(acc, c.l1)
  acc = fnv1a64_u64(acc, c.l2)
  acc = fnv1a64_u64(acc, c.l3)
  acc = fnv1a64_u64(acc, c.l4)
  fnv1a64_u64(acc, c.l5)
}

fn hash_fp2(h : UInt64, a : Fp2) -> UInt64 {
  hash_fp(hash_fp(h, a.c0), a.c1)
}

fn hash_fp6(h : UInt64, a : Fp6) -> UInt64 {
  hash_fp2(hash_fp2(hash_fp2(h, a.c0), a.c1), a.c2)
}

fn hash_fp12(h : UInt64, a : Fp12) -> UInt64 {
  hash_fp6(hash_fp6(h, a.c0), a.c1)
}

fn stage_bilinearity(g1 : G1Affine, g2 : G2Affine) -> (Bool, UInt64) {
  let a = 19UL
  let b = 29UL
  let ab = a * b

  let a_g1 = g1.to_jac().scalar_mul(a).to_affine()
  let b_g2 = g2.to_jac().scalar_mul(b).to_affine()
  let ab_g1 = g1.to_jac().scalar_mul(ab).to_affine()

  if !a_g1.is_on_curve() || !b_g2.is_on_curve() || !ab_g1.is_on_curve() {
    return (false, 0xDEAD0001UL)
  }

  let e_base = bls12_381_pairing(g1, g2)
  if e_base.eq(Fp12::one()) {
    return (false, 0xDEAD0002UL)
  }

  let e_ab = bls12_381_pairing(a_g1, b_g2)
  let e_lhs = bls12_381_pairing(ab_g1, g2)
  let e_pow = e_base.pow_u64(ab)

  if !e_ab.eq(e_lhs) || !e_ab.eq(e_pow) {
    return (false, 0xDEAD0003UL)
  }

  let mut h = 14695981039346656037UL
  h = hash_fp12(h, e_base)
  h = hash_fp12(h, e_ab)
  (true, h)
}

/// Verifies a 3-signer BLS aggregate signature via a single 4-pair multi-pairing:
///   e(-sum_i(sk_i * H_i), G2) * prod_i e(H_i, sk_i * G2) == 1 in GT.
fn stage_bls_aggregate_sig(g1 : G1Affine, g2 : G2Affine) -> (Bool, UInt64) {
  let g1j = g1.to_jac()
  let g2j = g2.to_jac()

  let sk1 = 107UL
  let sk2 = 251UL
  let sk3 = 509UL

  let m1 = 31337UL
  let m2 = 65537UL
  let m3 = 99991UL

  let h1 = g1j.scalar_mul(m1)
  let h2 = g1j.scalar_mul(m2)
  let h3 = g1j.scalar_mul(m3)

  let pk1 = g2j.scalar_mul(sk1).to_affine()
  let pk2 = g2j.scalar_mul(sk2).to_affine()
  let pk3 = g2j.scalar_mul(sk3).to_affine()

  let sig1 = h1.scalar_mul(sk1)
  let sig2 = h2.scalar_mul(sk2)
  let sig3 = h3.scalar_mul(sk3)
  let agg_sig = sig1.add(sig2).add(sig3).to_affine()

  let ps : FixedArray[G1Affine] = [
    agg_sig.neg(),
    h1.to_affine(),
    h2.to_affine(),
    h3.to_affine(),
  ]
  let qs : FixedArray[G2Affine] = [g2, pk1, pk2, pk3]

  let check = bls12_381_multi_pairing(ps, qs)
  if !check.eq(Fp12::one()) {
    return (false, 0xDEAD0004UL)
  }

  let mut h = 14695981039346656037UL
  h = hash_fp(h, agg_sig.x)
  h = hash_fp(h, agg_sig.y)
  h = hash_fp12(h, check)
  (true, h)
}

/// Verifies a KZG polynomial commitment opening proof for f(X) = 5 + 3X + 7X^2 + 2X^3
/// evaluated at z = 4 with SRS secret tau = 17:
///   f(4) = 5 + 12 + 112 + 128 = 257
///   q(X) = (f(X) - 257) / (X - 4) = 2X^2 + 15X + 63
///   e(C - [y]G1, G2) * e(-pi, [tau]G2 - [z]G2) == 1 in GT.
fn stage_kzg_opening(g1 : G1Affine, g2 : G2Affine) -> (Bool, UInt64) {
  let g1j = g1.to_jac()
  let g2j = g2.to_jac()

  let tau = 17UL
  let z = 4UL
  // f(17) = 5 + 3*17 + 7*289 + 2*4913 = 5 + 51 + 2023 + 9826 = 11905
  let f_tau = 5UL + 3UL * tau + 7UL * tau * tau + 2UL * tau * tau * tau
  let y_eval = 5UL + 3UL * z + 7UL * z * z + 2UL * z * z * z
  // q(17) = 2*289 + 15*17 + 63 = 578 + 255 + 63 = 896
  let q_tau = 2UL * tau * tau + 15UL * tau + 63UL

  let commit = g1j.scalar_mul(f_tau)
  let y_g1 = g1j.scalar_mul(y_eval)
  let lhs_g1 = commit.add(y_g1.neg()).to_affine()

  let proof = g1j.scalar_mul(q_tau).to_affine()
  let tau_sub_z_g2 = g2j.scalar_mul(tau - z).to_affine()

  let ps : FixedArray[G1Affine] = [lhs_g1, proof.neg()]
  let qs : FixedArray[G2Affine] = [g2, tau_sub_z_g2]

  let check = bls12_381_multi_pairing(ps, qs)
  if !check.eq(Fp12::one()) {
    return (false, 0xDEAD0005UL)
  }

  let mut h = 14695981039346656037UL
  h = hash_fp(h, lhs_g1.x)
  h = hash_fp(h, proof.x)
  h = hash_fp2(h, tau_sub_z_g2.x)
  h = hash_fp12(h, check)
  (true, h)
}

pub fn benchmark() -> UInt64 {
  let g1 = G1Affine::generator()
  let g2 = G2Affine::generator()
  if !g1.is_on_curve() || !g2.is_on_curve() {
    return 0xDEAD0000UL
  }

  // Indirect function-reference dispatch table (exercises Wasm 2.0 reference-types + multi-value)
  let stages : FixedArray[(G1Affine, G2Affine) -> (Bool, UInt64)] = [
    stage_bilinearity,
    stage_bls_aggregate_sig,
    stage_kzg_opening,
  ]

  let mut acc = 14695981039346656037UL
  for i = 0; i < stages.length(); i = i + 1 {
    let f = stages[i]
    let (ok, digest) = f(g1, g2)
    if !ok {
      return digest
    }
    acc = fnv1a64_u64(acc, digest)
  }
  acc
}
