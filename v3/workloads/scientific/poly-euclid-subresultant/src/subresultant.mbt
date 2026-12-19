///| Collins / Brown Subresultant Pseudo-Remainder Sequence (PRS) GCD in Z[x].

pub struct SubresultantStats {
  steps : Int
  max_coeff_bits : Int
}

fn poly_max_bits(p : ZPoly) -> Int {
  let mut m = 0
  for i = 0; i < p.coeffs.length(); i = i + 1 {
    let bl = p.coeffs[i].bit_length()
    if bl > m {
      m = bl
    }
  }
  m
}

pub fn subresultant_gcd_with_stats(
  a_in : ZPoly,
  b_in : ZPoly,
) -> (ZPoly, SubresultantStats) {
  if a_in.is_zero() {
    let g = b_in.primitive_pos_lc()
    return (g, { steps: 0, max_coeff_bits: poly_max_bits(g) })
  }
  if b_in.is_zero() {
    let g = a_in.primitive_pos_lc()
    return (g, { steps: 0, max_coeff_bits: poly_max_bits(g) })
  }

  let ca = a_in.pos_content()
  let cb = b_in.pos_content()
  let cg = bi_gcd(ca, cb)

  let pa = a_in.div_exact_scalar(ca)
  let pb = b_in.div_exact_scalar(cb)

  let mut a = if pa.deg() >= pb.deg() { pa } else { pb }
  let mut b = if pa.deg() >= pb.deg() { pb } else { pa }

  if b.deg() == 0 {
    let unit = ZPoly::from_ints([1]).scale(cg)
    return (unit, { steps: 0, max_coeff_bits: poly_max_bits(unit) })
  }

  let mut g = bi_one()
  let mut h = bi_one()
  let mut steps = 0
  let mut max_bits = poly_max_bits(a)
  let pb_bits = poly_max_bits(b)
  if pb_bits > max_bits {
    max_bits = pb_bits
  }

  while b.deg() > 0 {
    steps = steps + 1
    let delta = a.deg() - b.deg()
    let r = a.pseudo_rem(b)
    if r.is_zero() {
      let res = b.primitive_pos_lc().scale(cg)
      return (res, { steps, max_coeff_bits: max_bits })
    }
    if r.deg() == 0 {
      let unit = ZPoly::from_ints([1]).scale(cg)
      return (unit, { steps, max_coeff_bits: max_bits })
    }

    let r_bits = poly_max_bits(r)
    if r_bits > max_bits {
      max_bits = r_bits
    }

    let div_factor = g * bi_pow(h, delta)
    let next_b = r.div_exact_scalar(div_factor)
    a = b
    b = next_b
    g = a.lc()
    if delta == 0 {
      // h remains unchanged when deg(a) == deg(b) on initial step
      h = h
    } else if delta == 1 {
      h = g
    } else {
      h = bi_pow(g, delta) / bi_pow(h, delta - 1)
    }
  }

  let unit = ZPoly::from_ints([1]).scale(cg)
  (unit, { steps, max_coeff_bits: max_bits })
}

pub fn subresultant_gcd(a : ZPoly, b : ZPoly) -> ZPoly {
  let (g, _) = subresultant_gcd_with_stats(a, b)
  g
}
