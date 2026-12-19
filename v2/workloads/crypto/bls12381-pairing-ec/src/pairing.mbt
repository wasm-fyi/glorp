// BLS12-381 Optimal Ate Pairing:
// - Jacobian doubling & mixed addition line evaluation steps (M-type sextic twist)
// - Sparse Fp12 mul_by_014 accumulation
// - Multi-pairing shared-squaring Miller loop
// - Cyclotomic Final Exponentiation (Easy part + Hayashida-Hayasaka-Teruya Hard part)

priv struct LineCoeffs {
  c0 : Fp2
  c1 : Fp2
  c4 : Fp2
}

/// Jacobian doubling step on T in G2 with tangent line evaluated at P in G1.
/// Returns (2*T, sparse 014 line coefficients) via Wasm 2.0 multi-value return.
fn miller_double_step(t : G2Jac, p : G1Affine) -> (G2Jac, LineCoeffs) {
  let tmp0 = t.x.sqr()
  let tmp1 = t.y.sqr()
  let tmp2 = tmp1.sqr()
  let tmp3 = tmp1.add(t.x).sqr().sub(tmp0).sub(tmp2).double()
  let tmp4 = tmp0.double().add(tmp0)
  let tmp6 = t.x.add(tmp4)
  let tmp5 = tmp4.sqr()
  let z2 = t.z.sqr()

  let x3 = tmp5.sub(tmp3.double())
  let z3 = t.y.add(t.z).sqr().sub(tmp1).sub(z2)
  let y3 = tmp3.sub(x3).mul(tmp4).sub(tmp2.double().double().double())

  let c1 = tmp4.mul(z2).double().neg().mul_fp(p.x)
  let c0 = tmp6.sqr().sub(tmp0).sub(tmp5).sub(tmp1.double().double())
  let c4 = z3.mul(z2).double().mul_fp(p.y)

  ({ x: x3, y: y3, z: z3 }, { c0, c1, c4 })
}

/// Jacobian-affine mixed addition step T + Q on G2 with chord line evaluated at P in G1.
fn miller_add_step(t : G2Jac, q : G2Affine, p : G1Affine) -> (G2Jac, LineCoeffs) {
  let z1_2 = t.z.sqr()
  let h = q.x.mul(z1_2).sub(t.x)
  let rr = q.y.mul(z1_2.mul(t.z)).sub(t.y)
  let h2 = h.sqr()
  let h3 = h.mul(h2)
  let u1h2 = t.x.mul(h2)

  let x3 = rr.sqr().sub(h3).sub(u1h2.double())
  let y3 = rr.mul(u1h2.sub(x3)).sub(t.y.mul(h3))
  let z3 = t.z.mul(h)

  let c4 = z3.mul_fp(p.y)
  let c1 = rr.neg().mul_fp(p.x)
  let c0 = rr.mul(q.x).sub(q.y.mul(z3))

  ({ x: x3, y: y3, z: z3 }, { c0, c1, c4 })
}

/// Single-pair Optimal Ate Miller loop over BLS parameter x = -0xd201000000010000.
fn miller_loop(p : G1Affine, q : G2Affine) -> Fp12 {
  if p.infinity || q.infinity {
    return Fp12::one()
  }
  let mut t = q.to_jac()
  let mut f = Fp12::one()
  for i = 62; i >= 0; i = i - 1 {
    f = f.sqr()
    let (t_dbl, l_dbl) = miller_double_step(t, p)
    t = t_dbl
    f = f.mul_by_014(l_dbl.c0, l_dbl.c1, l_dbl.c4)
    if ((BLS_U >> i) & 1UL) != 0UL {
      let (t_add, l_add) = miller_add_step(t, q, p)
      t = t_add
      f = f.mul_by_014(l_add.c0, l_add.c1, l_add.c4)
    }
  }
  // Because x = -u < 0, conjugate the Miller loop accumulator
  f.conj()
}

/// Multi-pairing shared-squaring Miller loop: computes prod_k f_{x, Q_k}(P_k)
/// with a single shared Fp12 squaring per bit and a single final exponentiation.
fn multi_miller_loop(ps : FixedArray[G1Affine], qs : FixedArray[G2Affine]) -> Fp12 {
  let n = ps.length()
  let ts = FixedArray::make(n, G2Jac::identity())
  for k = 0; k < n; k = k + 1 {
    ts[k] = qs[k].to_jac()
  }
  let mut f = Fp12::one()
  for i = 62; i >= 0; i = i - 1 {
    f = f.sqr()
    let bit = ((BLS_U >> i) & 1UL) != 0UL
    for k = 0; k < n; k = k + 1 {
      if !ps[k].infinity && !qs[k].infinity {
        let (t_dbl, l_dbl) = miller_double_step(ts[k], ps[k])
        ts[k] = t_dbl
        f = f.mul_by_014(l_dbl.c0, l_dbl.c1, l_dbl.c4)
        if bit {
          let (t_add, l_add) = miller_add_step(ts[k], qs[k], ps[k])
          ts[k] = t_add
          f = f.mul_by_014(l_add.c0, l_add.c1, l_add.c4)
        }
      }
    }
  }
  f.conj()
}

/// Full BLS12-381 Final Exponentiation:
/// 1. Easy part: y = f^{(p^6 - 1)(p^2 + 1)} (maps into cyclotomic subgroup G_{Phi_6}(Fp2))
/// 2. Hard part: Hayashida-Hayasaka-Teruya cyclotomic exponentiation using Granger-Scott squarings.
fn final_exponentiation(f : Fp12) -> Fp12 {
  // Easy part
  let f1 = f.conj().mul(f.inv())
  let y = f1.frob2().mul(f1)

  // Hard part: (x - 1)^2 * (x + p) * (x^2 + p^2 - 1) + 3 = 3 * (p^4 - p^2 + 1) / r
  let fa = y.cyclotomic_pow_x().mul(y.conj())
  let fb = fa.cyclotomic_pow_x().mul(fa.conj())
  let fc = fb.cyclotomic_pow_x().mul(fb.frob1())
  let fd = fc.cyclotomic_pow_x().cyclotomic_pow_x().mul(fc.frob2()).mul(fc.conj())
  fd.mul(y.cyclotomic_sqr().mul(y))
}

fn bls12_381_pairing(p : G1Affine, q : G2Affine) -> Fp12 {
  final_exponentiation(miller_loop(p, q))
}

fn bls12_381_multi_pairing(ps : FixedArray[G1Affine], qs : FixedArray[G2Affine]) -> Fp12 {
  final_exponentiation(multi_miller_loop(ps, qs))
}
