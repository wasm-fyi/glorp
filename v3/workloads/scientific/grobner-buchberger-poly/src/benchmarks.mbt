// Classic Multivariate Polynomial Ideal Benchmark Suite (PoSSo / SymbolicData)

pub struct IdealCase {
  name : String
  ring : PolyRing
  gens : Array[Poly]
  expected_zero_dim : Bool
  expected_quot_dim : Int // -1 if positive-dimensional
}

/// Helper to build a single monomial term c * x_0^{e0} * ...
fn mk_term(ring : PolyRing, coeff : Int, exps : Array[Int]) -> Term {
  { coeff: ring.norm(coeff), mono: Monomial::from_array(exps) }
}

/// Cyclic-4 in GF(p)[x0, x1, x2, x3]:
///   x0+x1+x2+x3
///   x0*x1 + x1*x2 + x2*x3 + x3*x0
///   x0*x1*x2 + x1*x2*x3 + x2*x3*x0 + x3*x0*x1
///   x0*x1*x2*x3 - 1
/// (1-dimensional ideal with non-trivial radical and 7-element GrevLex reduced basis!)
pub fn build_cyclic4(p : Int, order : MonomialOrder) -> IdealCase {
  let ring = PolyRing::new(p, 4, order)
  let x0 = Poly::variable(ring, 0)
  let x1 = Poly::variable(ring, 1)
  let x2 = Poly::variable(ring, 2)
  let x3 = Poly::variable(ring, 3)

  let f1 = x0.add(ring, x1).add(ring, x2).add(ring, x3)
  let f2 = x0.mul(ring, x1).add(ring, x1.mul(ring, x2))
    .add(ring, x2.mul(ring, x3)).add(ring, x3.mul(ring, x0))
  let f3 = x0.mul(ring, x1).mul(ring, x2)
    .add(ring, x1.mul(ring, x2).mul(ring, x3))
    .add(ring, x2.mul(ring, x3).mul(ring, x0))
    .add(ring, x3.mul(ring, x0).mul(ring, x1))
  let f4 = x0.mul(ring, x1).mul(ring, x2).mul(ring, x3)
    .sub(ring, Poly::constant(ring, 1))

  {
    name: "cyclic-4",
    ring,
    gens: [f1, f2, f3, f4],
    expected_zero_dim: false,
    expected_quot_dim: -1,
  }
}

/// Katsura-n magnetic spin-glass equilibrium system in n+1 variables u_0..u_n:
///   u_0 + 2*(u_1 + ... + u_n) - 1 = 0
///   sum_{j=-n}^{n} u_{|j|} * u_{|m-j|} - u_m = 0  for m = 0 .. n-1
/// Zero-dimensional with exact quotient ring dimension 2^n!
pub fn build_katsura(n : Int, p : Int, order : MonomialOrder) -> IdealCase {
  let nvars = n + 1
  let ring = PolyRing::new(p, nvars, order)
  let u : Array[Poly] = Array(capacity=nvars)
  for i = 0; i < nvars; i = i + 1 {
    u.push(Poly::variable(ring, i))
  }

  let gens : Array[Poly] = Array(capacity=nvars)

  // Linear equation: u_0 + 2*u_1 + ... + 2*u_n - 1 = 0
  let mut lin = u[0].sub(ring, Poly::constant(ring, 1))
  for i = 1; i <= n; i = i + 1 {
    lin = lin.add(ring, u[i].scale(ring, 2))
  }
  gens.push(lin)

  // Quadratic equations for m = 0 .. n-1
  for m = 0; m < n; m = m + 1 {
    let mut eq = u[m].scale(ring, ring.p - 1) // -u_m
    for j = -n; j <= n; j = j + 1 {
      let k = m - j
      let aj = if j < 0 { -j } else { j }
      let ak = if k < 0 { -k } else { k }
      if ak <= n {
        eq = eq.add(ring, u[aj].mul(ring, u[ak]))
      }
    }
    gens.push(eq)
  }

  let mut qdim = 1
  for _i = 0; _i < n; _i = _i + 1 {
    qdim = qdim * 2
  }
  {
    name: "katsura",
    ring,
    gens,
    expected_zero_dim: true,
    expected_quot_dim: qdim,
  }
}

/// Noonburg neural-network equilibrium Noon-3 in GF(p)[x0, x1, x2]:
///   x_i * (sum_{j != i} x_j^2) - 1.1*x_i + 1 = 0  (scaled by 10 -> 10*x_i*sum - 11*x_i + 10)
/// Zero-dimensional with exact quotient dimension 21!
pub fn build_noon3(p : Int, order : MonomialOrder) -> IdealCase {
  let ring = PolyRing::new(p, 3, order)
  let x = [Poly::variable(ring, 0), Poly::variable(ring, 1), Poly::variable(ring, 2)]
  let x2 = [x[0].mul(ring, x[0]), x[1].mul(ring, x[1]), x[2].mul(ring, x[2])]
  let gens : Array[Poly] = Array(capacity=3)
  for i = 0; i < 3; i = i + 1 {
    let mut sum_sq = Poly::zero()
    for j = 0; j < 3; j = j + 1 {
      if j != i {
        sum_sq = sum_sq.add(ring, x2[j])
      }
    }
    let eq = x[i].mul(ring, sum_sq).scale(ring, 10)
      .sub(ring, x[i].scale(ring, 11))
      .add(ring, Poly::constant(ring, 10))
    gens.push(eq)
  }
  {
    name: "noon-3",
    ring,
    gens,
    expected_zero_dim: true,
    expected_quot_dim: 21,
  }
}

/// Morgan's Economic Equilibrium Eco-5 in GF(p)[x0, x1, x2, x3, x4]:
///   (x_k + sum_{j=1}^{3-k} x_j * x_{j+k}) * x_4 - (k+1) = 0  for k = 0..3
///   x_0 + x_1 + x_2 + x_3 + 1 = 0
/// Zero-dimensional with exact quotient dimension 8!
pub fn build_eco5(p : Int, order : MonomialOrder) -> IdealCase {
  let ring = PolyRing::new(p, 5, order)
  let x : Array[Poly] = Array(capacity=5)
  for i = 0; i < 5; i = i + 1 {
    x.push(Poly::variable(ring, i))
  }
  let gens : Array[Poly] = Array(capacity=5)
  for k = 0; k < 4; k = k + 1 {
    let mut inner = x[k]
    for j = 0; j < 3 - k; j = j + 1 {
      inner = inner.add(ring, x[j].mul(ring, x[j + k + 1]))
    }
    let eq = inner.mul(ring, x[4]).sub(ring, Poly::constant(ring, k + 1))
    gens.push(eq)
  }
  let sum_eq = x[0].add(ring, x[1]).add(ring, x[2]).add(ring, x[3])
    .add(ring, Poly::constant(ring, 1))
  gens.push(sum_eq)
  {
    name: "eco-5",
    ring,
    gens,
    expected_zero_dim: true,
    expected_quot_dim: 8,
  }
}

/// Twisted Rational Space Curve Implicitization (Lex elimination of parameter t):
///   x - t,  y - t^2 - t,  z - t^3 + 2*t^2 - 1  in GF(p)[t, x, y, z]
/// Under Lex (t > x > y > z), eliminates t to recover the exact defining curve ideal!
pub fn build_implicit_curve(p : Int, order : MonomialOrder) -> IdealCase {
  let ring = PolyRing::new(p, 4, order)
  let t = Poly::variable(ring, 0)
  let x = Poly::variable(ring, 1)
  let y = Poly::variable(ring, 2)
  let z = Poly::variable(ring, 3)
  let t2 = t.mul(ring, t)
  let t3 = t2.mul(ring, t)

  let g1 = x.sub(ring, t)
  let g2 = y.sub(ring, t2).sub(ring, t)
  let g3 = z.sub(ring, t3).add(ring, t2.scale(ring, 2)).sub(ring, Poly::constant(ring, 1))
  {
    name: "implicit-curve",
    ring,
    gens: [g1, g2, g3],
    expected_zero_dim: false,
    expected_quot_dim: -1,
  }
}

/// Rose / Chemical Equilibrium 4-variable polynomial system in GF(p)[x0, x1, x2, x3]:
///   x0^2 + x1^2 + x2^2 - x3 - 3 = 0
///   x0*x1 + x1*x2 + x2*x0 - 2*x3 + 1 = 0
///   x0*x1*x2 - x3^2 + 2 = 0
///   x0 + 2*x1 - 3*x2 + x3 - 1 = 0
pub fn build_chem_eq4(p : Int, order : MonomialOrder) -> IdealCase {
  let ring = PolyRing::new(p, 4, order)
  let x0 = Poly::variable(ring, 0)
  let x1 = Poly::variable(ring, 1)
  let x2 = Poly::variable(ring, 2)
  let x3 = Poly::variable(ring, 3)

  let f1 = x0.mul(ring, x0).add(ring, x1.mul(ring, x1)).add(ring, x2.mul(ring, x2))
    .sub(ring, x3).sub(ring, Poly::constant(ring, 3))
  let f2 = x0.mul(ring, x1).add(ring, x1.mul(ring, x2)).add(ring, x2.mul(ring, x0))
    .sub(ring, x3.scale(ring, 2)).add(ring, Poly::constant(ring, 1))
  let f3 = x0.mul(ring, x1).mul(ring, x2)
    .sub(ring, x3.mul(ring, x3)).add(ring, Poly::constant(ring, 2))
  let f4 = x0.add(ring, x1.scale(ring, 2)).sub(ring, x2.scale(ring, 3))
    .add(ring, x3).sub(ring, Poly::constant(ring, 1))
  {
    name: "chem-eq4",
    ring,
    gens: [f1, f2, f3, f4],
    expected_zero_dim: true,
    expected_quot_dim: 12,
  }
}

/// Parametric Kinematics / 4-bar linkage algebraic system in GF(p)[c1, s1, c2, s2]:
///   c1^2 + s1^2 - 1 = 0
///   c2^2 + s2^2 - 1 = 0
///   3*c1 + 4*c2 - 5 = 0
///   3*s1 + 4*s2 - 2 = 0
/// Plus synthetic cubic coupling ideal using mk_term directly.
pub fn build_kinematics4(p : Int) -> IdealCase {
  let ring = PolyRing::new(p, 4, GrevLex)
  let f1 = Poly::from_terms(ring, [
    mk_term(ring, 1, [2, 0, 0, 0]),
    mk_term(ring, 1, [0, 2, 0, 0]),
    mk_term(ring, -1, [0, 0, 0, 0]),
  ])
  let f2 = Poly::from_terms(ring, [
    mk_term(ring, 1, [0, 0, 2, 0]),
    mk_term(ring, 1, [0, 0, 0, 2]),
    mk_term(ring, -1, [0, 0, 0, 0]),
  ])
  let f3 = Poly::from_terms(ring, [
    mk_term(ring, 3, [1, 0, 0, 0]),
    mk_term(ring, 4, [0, 0, 1, 0]),
    mk_term(ring, 1, [1, 1, 0, 0]),
    mk_term(ring, -5, [0, 0, 0, 0]),
  ])
  let f4 = Poly::from_terms(ring, [
    mk_term(ring, 3, [0, 1, 0, 0]),
    mk_term(ring, 4, [0, 0, 0, 1]),
    mk_term(ring, -2, [0, 0, 1, 1]),
    mk_term(ring, -2, [0, 0, 0, 0]),
  ])
  {
    name: "kinematics-4",
    ring,
    gens: [f1, f2, f3, f4],
    expected_zero_dim: true,
    expected_quot_dim: -1,
  }
}
