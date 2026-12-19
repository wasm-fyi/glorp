///| Sturm sequence real root counting and isolation over exact rationals.

pub fn square_free_part(p : ZPoly) -> ZPoly {
  if p.deg() <= 1 {
    return p.pos_primitive()
  }
  let dp = p.deriv()
  let g = subresultant_gcd(p, dp)
  match p.exact_div_opt(g) {
    Some(sf) => sf.pos_primitive()
    None => p.pos_primitive()
  }
}

pub fn build_sturm_sequence(p_in : ZPoly) -> Array[ZPoly] {
  let s0 = square_free_part(p_in)
  if s0.deg() <= 0 {
    return [s0]
  }
  let s1 = s0.deriv().pos_primitive()
  let seq : Array[ZPoly] = [s0, s1]
  let mut k = 1
  while seq[k].deg() > 0 {
    let a = seq[k - 1]
    let b = seq[k]
    let delta = a.deg() - b.deg()
    let r = a.pseudo_rem(b)
    if r.is_zero() {
      break
    }
    // Preserve Sturm sign: pseudo_rem multiplies by lc(b)^(delta + 1).
    // If lc(b) < 0 and (delta + 1) is odd, the multiplier is negative so -(A mod B) has the sign of +r.
    let mult_is_neg = b.lc() < bi_zero() && ((delta + 1) & 1) == 1
    let signed_neg_rem = if mult_is_neg { r } else { r.neg() }
    seq.push(signed_neg_rem.pos_primitive())
    k = k + 1
  }
  seq
}

///| Evaluates sign(P(num / den)) in {-1, 0, +1} assuming den > 0.
pub fn eval_sign_rat(
  p : ZPoly,
  num : @bigint.BigInt,
  den : @bigint.BigInt,
) -> Int {
  let z = bi_zero()
  if p.is_zero() {
    return 0
  }
  let d = p.deg()
  let mut acc = z
  let mut num_pow = bi_one()
  // Precompute den^i or accumulate homogeneously:
  // sum_{i=0..d} c_i * num^i * den^(d - i)
  let den_pows : Array[@bigint.BigInt] = Array::make(d + 1, bi_one())
  for i = 1; i <= d; i = i + 1 {
    den_pows[i] = den_pows[i - 1] * den
  }
  for i = 0; i <= d; i = i + 1 {
    let ci = p.coeffs[i]
    if !ci.is_zero() {
      acc = acc + ci * num_pow * den_pows[d - i]
    }
    if i < d {
      num_pow = num_pow * num
    }
  }
  if acc > z {
    1
  } else if acc < z {
    -1
  } else {
    0
  }
}

fn count_sign_changes(signs : Array[Int]) -> Int {
  let mut changes = 0
  let mut prev = 0
  for i = 0; i < signs.length(); i = i + 1 {
    let s = signs[i]
    if s != 0 {
      if prev != 0 && s != prev {
        changes = changes + 1
      }
      prev = s
    }
  }
  changes
}

pub fn sturm_variations_rat(
  seq : Array[ZPoly],
  num : @bigint.BigInt,
  den : @bigint.BigInt,
) -> Int {
  let signs : Array[Int] = Array::make(seq.length(), 0)
  for i = 0; i < seq.length(); i = i + 1 {
    signs[i] = eval_sign_rat(seq[i], num, den)
  }
  count_sign_changes(signs)
}

pub fn sturm_variations_inf(seq : Array[ZPoly], pos_inf : Bool) -> Int {
  let z = bi_zero()
  let signs : Array[Int] = Array::make(seq.length(), 0)
  for i = 0; i < seq.length(); i = i + 1 {
    let p = seq[i]
    if p.is_zero() {
      signs[i] = 0
    } else {
      let lcs = if p.lc() > z { 1 } else { -1 }
      if pos_inf || (p.deg() & 1) == 0 {
        signs[i] = lcs
      } else {
        signs[i] = -lcs
      }
    }
  }
  count_sign_changes(signs)
}

///| Counts distinct real roots strictly in (lo, hi], or total over R.
pub fn count_roots_in_interval(
  seq : Array[ZPoly],
  lo_num : @bigint.BigInt,
  lo_den : @bigint.BigInt,
  hi_num : @bigint.BigInt,
  hi_den : @bigint.BigInt,
) -> Int {
  let v_lo = sturm_variations_rat(seq, lo_num, lo_den)
  let v_hi = sturm_variations_rat(seq, hi_num, hi_den)
  v_lo - v_hi
}

pub struct RootBracket {
  lo_num : @bigint.BigInt
  hi_num : @bigint.BigInt
  den : @bigint.BigInt
}

fn isolate_rec(
  seq : Array[ZPoly],
  lo_n : @bigint.BigInt,
  hi_n : @bigint.BigInt,
  den : @bigint.BigInt,
  min_depth : Int,
  depth : Int,
  out : Array[RootBracket],
) -> Unit {
  let n_roots = sturm_variations_rat(seq, lo_n, den) - sturm_variations_rat(seq, hi_n, den)
  if n_roots <= 0 {
    return
  }
  if n_roots == 1 && depth >= min_depth {
    out.push({ lo_num: lo_n, hi_num: hi_n, den })
    return
  }
  if depth >= 20 {
    out.push({ lo_num: lo_n, hi_num: hi_n, den })
    return
  }
  let two = @bigint.BigInt::from_int(2)
  let lo2 = lo_n * two
  let hi2 = hi_n * two
  let mid2 = lo_n + hi_n
  let den2 = den * two
  isolate_rec(seq, lo2, mid2, den2, min_depth, depth + 1, out)
  isolate_rec(seq, mid2, hi2, den2, min_depth, depth + 1, out)
}

pub fn isolate_real_roots(
  seq : Array[ZPoly],
  lo_int : Int,
  hi_int : Int,
  min_depth : Int,
) -> Array[RootBracket] {
  let out : Array[RootBracket] = []
  let lo_n = @bigint.BigInt::from_int(lo_int)
  let hi_n = @bigint.BigInt::from_int(hi_int)
  let den = bi_one()
  if eval_sign_rat(seq[0], lo_n, den) == 0 {
    out.push({ lo_num: lo_n, hi_num: lo_n, den })
  }
  isolate_rec(seq, lo_n, hi_n, den, min_depth, 0, out)
  out
}
