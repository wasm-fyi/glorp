pub enum AccessNode {
  Leaf(Int, String)
  Threshold(Int, Array[AccessNode])
}

pub struct Share {
  id : Int
  role : String
  value : @bigint.BigInt
}

pub struct FieldCtx {
  p : @bigint.BigInt
}

pub fn FieldCtx::new_mersenne127() -> FieldCtx {
  // Prime p = 2^127 - 1 = 170141183460469231731687303715884105727
  let one = @bigint.BigInt::from_int(1)
  let p = (one << 127) - one
  { p, }
}

pub fn FieldCtx::norm(self : FieldCtx, x : @bigint.BigInt) -> @bigint.BigInt {
  let r = x % self.p
  if r.compare_int(0) < 0 {
    r + self.p
  } else {
    r
  }
}

pub fn FieldCtx::add(
  self : FieldCtx,
  a : @bigint.BigInt,
  b : @bigint.BigInt,
) -> @bigint.BigInt {
  self.norm(a + b)
}

pub fn FieldCtx::sub(
  self : FieldCtx,
  a : @bigint.BigInt,
  b : @bigint.BigInt,
) -> @bigint.BigInt {
  self.norm(a - b)
}

pub fn FieldCtx::mul(
  self : FieldCtx,
  a : @bigint.BigInt,
  b : @bigint.BigInt,
) -> @bigint.BigInt {
  self.norm(a * b)
}

pub fn FieldCtx::inv(self : FieldCtx, a : @bigint.BigInt) -> @bigint.BigInt {
  let x = self.norm(a)
  if x.is_zero() {
    abort("division by zero in F_p")
  }
  let exp = self.p - @bigint.BigInt::from_int(2)
  x.pow(exp, modulus=self.p)
}

pub fn eval_poly(
  field : FieldCtx,
  coeffs : Array[@bigint.BigInt],
  x : @bigint.BigInt,
) -> @bigint.BigInt {
  // Horner evaluation via tail-recursive accumulator
  fn step(idx : Int, acc : @bigint.BigInt) -> @bigint.BigInt {
    if idx < 0 {
      acc
    } else {
      let nxt = field.add(field.mul(acc, x), coeffs[idx])
      step(idx - 1, nxt)
    }
  }
  step(coeffs.length() - 1, @bigint.BigInt::from_int(0))
}

/// Tail-recursive Lagrange interpolation at x = 0 over F_p.
pub fn lagrange_at_zero(
  field : FieldCtx,
  points : Array[(Int, @bigint.BigInt)],
) -> @bigint.BigInt {
  let n = points.length()

  fn prod_loop(
    i : Int,
    j : Int,
    xi : @bigint.BigInt,
    num : @bigint.BigInt,
    den : @bigint.BigInt,
  ) -> (@bigint.BigInt, @bigint.BigInt) {
    if j >= n {
      (num, den)
    } else if j == i {
      prod_loop(i, j + 1, xi, num, den)
    } else {
      let xj = @bigint.BigInt::from_int(points[j].0)
      let nxt_num = field.mul(num, field.sub(@bigint.BigInt::from_int(0), xj))
      let nxt_den = field.mul(den, field.sub(xi, xj))
      prod_loop(i, j + 1, xi, nxt_num, nxt_den)
    }
  }

  fn sum_terms(i : Int, acc : @bigint.BigInt) -> @bigint.BigInt {
    if i >= n {
      acc
    } else {
      let xi = @bigint.BigInt::from_int(points[i].0)
      let yi = points[i].1
      let one = @bigint.BigInt::from_int(1)
      let (num, den) = prod_loop(i, 0, xi, one, one)
      let li = field.mul(num, field.inv(den))
      let term = field.mul(yi, li)
      sum_terms(i + 1, field.add(acc, term))
    }
  }

  sum_terms(0, @bigint.BigInt::from_int(0))
}
