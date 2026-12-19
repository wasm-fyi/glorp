/// Extended twisted Edwards point in WasmGC struct representation
priv struct R255Point {
  x : Fe
  y : Fe
  z : Fe
  t : Fe
}

priv struct R255Consts {
  d : Fe
  d2 : Fe
  sqrt_m1 : Fe
  inv_sqrt_amd : Fe
  sqrt_ad_m1 : Fe
  one_minus_d_sq : Fe
  d_minus_one_sq : Fe
}

fn r255_sqrt_ratio_m1_raw(u : Fe, v : Fe, sqrt_m1 : Fe) -> (Bool, Fe) {
  let v2 = fe_sq(v)
  let v3 = fe_mul(v2, v)
  let v4 = fe_sq(v2)
  let v7 = fe_mul(v3, v4)
  let uv7 = fe_mul(u, v7)
  let r = fe_mul(fe_mul(u, v3), fe_pow22523(uv7))
  let check = fe_mul(v, fe_sq(r))
  if fe_eq(check, u) {
    return (true, r)
  }
  let neg_u = fe_neg(u)
  if fe_eq(check, neg_u) {
    return (true, fe_mul(r, sqrt_m1))
  }
  let neg_u_i = fe_mul(neg_u, sqrt_m1)
  if fe_eq(check, neg_u_i) {
    return (false, fe_mul(r, sqrt_m1))
  }
  (false, r)
}

fn r255_make_consts() -> R255Consts {
  let num = fe_neg(fe_from_small(121665L))
  let den = fe_from_small(121666L)
  let d = fe_mul(num, fe_inv(den))
  let d2 = fe_add(d, d)

  let two = fe_from_small(2L)
  let t = fe_pow22523(two)
  let sqrt_m1 = fe_mul(fe_sq(t), two)

  let one = fe_one()
  let amd = fe_sub(fe_neg(one), d)
  let (_, inv_sqrt_amd) = r255_sqrt_ratio_m1_raw(one, amd, sqrt_m1)
  let sqrt_ad_m1 = fe_mul(amd, inv_sqrt_amd)

  let one_minus_d_sq = fe_sub(one, fe_sq(d))
  let d_minus_one_sq = fe_sq(fe_sub(d, one))
  { d, d2, sqrt_m1, inv_sqrt_amd, sqrt_ad_m1, one_minus_d_sq, d_minus_one_sq }
}

fn r255_identity() -> R255Point {
  { x: fe_zero(), y: fe_one(), z: fe_one(), t: fe_zero() }
}

fn r255_neg(p : R255Point) -> R255Point {
  { x: fe_neg(p.x), y: p.y, z: p.z, t: fe_neg(p.t) }
}

fn r255_dbl(p : R255Point) -> R255Point {
  let a = fe_sq(p.x)
  let b = fe_sq(p.y)
  let z2 = fe_sq(p.z)
  let c = fe_add(z2, z2)
  let d = fe_neg(a)
  let xy = fe_add(p.x, p.y)
  let e = fe_sub(fe_sub(fe_sq(xy), a), b)
  let g = fe_add(d, b)
  let f = fe_sub(g, c)
  let h = fe_sub(d, b)
  { x: fe_mul(e, f), y: fe_mul(g, h), z: fe_mul(f, g), t: fe_mul(e, h) }
}

fn r255_add(c_ctx : R255Consts, p : R255Point, q : R255Point) -> R255Point {
  let a = fe_mul(fe_sub(p.y, p.x), fe_sub(q.y, q.x))
  let b = fe_mul(fe_add(p.y, p.x), fe_add(q.y, q.x))
  let c = fe_mul(fe_mul(p.t, q.t), c_ctx.d2)
  let zz = fe_mul(p.z, q.z)
  let d = fe_add(zz, zz)
  let e = fe_sub(b, a)
  let f = fe_sub(d, c)
  let g = fe_add(d, c)
  let h = fe_add(b, a)
  { x: fe_mul(e, f), y: fe_mul(g, h), z: fe_mul(f, g), t: fe_mul(e, h) }
}

fn r255_sub(c_ctx : R255Consts, p : R255Point, q : R255Point) -> R255Point {
  r255_add(c_ctx, p, r255_neg(q))
}

fn r255_mul_u64(c_ctx : R255Consts, p : R255Point, k : UInt64) -> R255Point {
  let tbl = FixedArray::make(16, r255_identity())
  tbl[1] = p
  for i = 2; i < 16; i = i + 1 {
    tbl[i] = r255_add(c_ctx, tbl[i - 1], p)
  }
  let mut acc = r255_identity()
  let mut started = false
  for nib = 15; nib >= 0; nib = nib - 1 {
    let d = ((k >> (nib * 4)) & 0xFUL).to_int()
    if started {
      acc = r255_dbl(r255_dbl(r255_dbl(r255_dbl(acc))))
    }
    if d != 0 {
      if !started {
        acc = tbl[d]
        started = true
      } else {
        acc = r255_add(c_ctx, acc, tbl[d])
      }
    }
  }
  acc
}

fn r255_encode(c_ctx : R255Consts, p : R255Point) -> Bytes {
  let u1 = fe_mul(fe_add(p.z, p.y), fe_sub(p.z, p.y))
  let u2 = fe_mul(p.x, p.y)
  let (_, inv_sqrt) = r255_sqrt_ratio_m1_raw(fe_one(), fe_mul(u1, fe_sq(u2)), c_ctx.sqrt_m1)
  let den1 = fe_mul(inv_sqrt, u1)
  let den2 = fe_mul(inv_sqrt, u2)
  let z_inv = fe_mul(fe_mul(den1, den2), p.t)
  let ix = fe_mul(p.x, c_ctx.sqrt_m1)
  let iy = fe_mul(p.y, c_ctx.sqrt_m1)
  let enchanted = fe_mul(den1, c_ctx.inv_sqrt_amd)

  let rotate = fe_is_neg(fe_mul(p.t, z_inv))
  let x = if rotate { iy } else { p.x }
  let mut y = if rotate { ix } else { p.y }
  let den_inv = if rotate { enchanted } else { den2 }
  if fe_is_neg(fe_mul(x, z_inv)) {
    y = fe_neg(y)
  }
  let s = fe_abs(fe_mul(fe_sub(p.z, y), den_inv))
  fe_to_bytes(s)
}

fn r255_map_elligator(c_ctx : R255Consts, t : Fe) -> R255Point {
  let one = fe_one()
  let r = fe_mul(c_ctx.sqrt_m1, fe_sq(t))
  let u = fe_mul(fe_add(r, one), c_ctx.one_minus_d_sq)
  let mut c = fe_neg(one)
  let v = fe_mul(fe_sub(c, fe_mul(r, c_ctx.d)), fe_add(r, c_ctx.d))

  let (was_sq, s0) = r255_sqrt_ratio_m1_raw(u, v, c_ctx.sqrt_m1)
  let mut s = s0
  if !was_sq {
    s = fe_neg(fe_abs(fe_mul(s0, t)))
    c = r
  }
  let n_val = fe_sub(fe_mul(fe_mul(c, fe_sub(r, one)), c_ctx.d_minus_one_sq), v)
  let w0 = fe_mul(fe_add(s, s), v)
  let w1 = fe_mul(n_val, c_ctx.sqrt_ad_m1)
  let ss = fe_sq(s)
  let w2 = fe_sub(one, ss)
  let w3 = fe_add(one, ss)
  {
    x: fe_mul(w0, w3),
    y: fe_mul(w2, w1),
    z: fe_mul(w1, w3),
    t: fe_mul(w0, w2),
  }
}

fn r255_generator(c_ctx : R255Consts) -> R255Point {
  // Canonical Ristretto255 generator via Elligator map of deterministic seed 1 + 2
  let p0 = r255_map_elligator(c_ctx, fe_from_small(1L))
  let p1 = r255_map_elligator(c_ctx, fe_from_small(2L))
  r255_add(c_ctx, p0, p1)
}
