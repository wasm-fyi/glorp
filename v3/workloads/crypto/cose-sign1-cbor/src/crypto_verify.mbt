/// ES256 (ECDSA P-256 / secp256r1) & EdDSA (Ed25519) sign/verify using @bigint.BigInt.

fn mod_pos(a : @bigint.BigInt, m : @bigint.BigInt) -> @bigint.BigInt {
  let r = a % m
  if r.compare_int(0) < 0 { r + m } else { r }
}

fn mod_inv(a : @bigint.BigInt, m : @bigint.BigInt) -> @bigint.BigInt {
  let two = @bigint.BigInt::from_int(2)
  mod_pos(a, m).pow(m - two, modulus=m)
}

fn bigint_from_be(b : Bytes) -> @bigint.BigInt {
  @bigint.BigInt::from_octets(b[:])
}

fn bigint_to_be32(x : @bigint.BigInt) -> Bytes {
  x.to_octets(length=32)
}

fn bigint_from_le(b : Bytes) -> @bigint.BigInt {
  let n = b.length()
  let rev = FixedArray::make(n, b'\x00')
  for i = 0; i < n; i = i + 1 {
    rev[i] = b[n - 1 - i]
  }
  @bigint.BigInt::from_octets(Bytes::from_array(rev)[:])
}

fn bigint_to_le32(x : @bigint.BigInt) -> Bytes {
  let be = x.to_octets(length=32)
  let le = FixedArray::make(32, b'\x00')
  for i = 0; i < 32; i = i + 1 {
    le[i] = be[31 - i]
  }
  Bytes::from_array(le)
}

// ============================================================================
// NIST P-256 (secp256r1) Affine/Jacobian ECDSA (ES256, COSE alg = -7)
// ============================================================================

priv struct P256Params {
  p : @bigint.BigInt
  n : @bigint.BigInt
  b : @bigint.BigInt
  gx : @bigint.BigInt
  gy : @bigint.BigInt
}

fn p256_params() -> P256Params {
  let p = bigint_from_be(b"\xff\xff\xff\xff\x00\x00\x00\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff\xff")
  let n = bigint_from_be(b"\xff\xff\xff\xff\x00\x00\x00\x00\xff\xff\xff\xff\xff\xff\xff\xff\xbc\xe6\xfa\xad\xa7\x17\x9e\x84\xf3\xb9\xca\xc2\xfc\x63\x25\x51")
  let b = bigint_from_be(b"\x5a\xc6\x35\xd8\xaa\x3a\x93\xe7\xb3\xeb\xbd\x55\x76\x98\x86\xbc\x65\x1d\x06\xb0\xcc\x53\xb0\xf6\x3b\xce\x3c\x3e\x27\xd2\x60\x4b")
  let gx = bigint_from_be(b"\x6b\x17\xd1\xf2\xe1\x2c\x42\x47\xf8\xbc\xe6\xe5\x63\xa4\x40\xf2\x77\x03\x7d\x81\x2d\xeb\x33\xa0\xf4\xa1\x39\x45\xd8\x98\xc2\x96")
  let gy = bigint_from_be(b"\x4f\xe3\x42\xe2\xfe\x1a\x7f\x9b\x8e\xe7\xeb\x4a\x7c\x0f\x9e\x16\x2b\xce\x33\x57\x6b\x31\x5e\xce\xcb\xb6\x40\x68\x37\xbf\x51\xf5")
  { p, n, b, gx, gy }
}

priv struct P256Jac {
  x : @bigint.BigInt
  y : @bigint.BigInt
  z : @bigint.BigInt
}

fn p256_inf() -> P256Jac {
  {
    x: @bigint.BigInt::from_int(0),
    y: @bigint.BigInt::from_int(1),
    z: @bigint.BigInt::from_int(0),
  }
}

fn p256_dbl(pp : P256Params, q : P256Jac) -> P256Jac {
  if q.z.is_zero() || q.y.is_zero() {
    return p256_inf()
  }
  let p = pp.p
  let y2 = mod_pos(q.y * q.y, p)
  let s = mod_pos(@bigint.BigInt::from_int(4) * q.x * y2, p)
  let z2 = mod_pos(q.z * q.z, p)
  // a = -3 => M = 3*(X - Z^2)*(X + Z^2)
  let m = mod_pos(@bigint.BigInt::from_int(3) * (q.x - z2) * (q.x + z2), p)
  let x3 = mod_pos(m * m - @bigint.BigInt::from_int(2) * s, p)
  let y4 = mod_pos(y2 * y2, p)
  let y3 = mod_pos(m * (s - x3) - @bigint.BigInt::from_int(8) * y4, p)
  let z3 = mod_pos(@bigint.BigInt::from_int(2) * q.y * q.z, p)
  { x: x3, y: y3, z: z3 }
}

fn p256_add(pp : P256Params, p1 : P256Jac, p2 : P256Jac) -> P256Jac {
  if p1.z.is_zero() { return p2 }
  if p2.z.is_zero() { return p1 }
  let p = pp.p
  let z1z1 = mod_pos(p1.z * p1.z, p)
  let z2z2 = mod_pos(p2.z * p2.z, p)
  let u1 = mod_pos(p1.x * z2z2, p)
  let u2 = mod_pos(p2.x * z1z1, p)
  let s1 = mod_pos(p1.y * p2.z * z2z2, p)
  let s2 = mod_pos(p2.y * p1.z * z1z1, p)
  if u1 == u2 {
    if s1 == s2 {
      return p256_dbl(pp, p1)
    } else {
      return p256_inf()
    }
  }
  let h = mod_pos(u2 - u1, p)
  let r = mod_pos(s2 - s1, p)
  let hh = mod_pos(h * h, p)
  let hhh = mod_pos(h * hh, p)
  let v = mod_pos(u1 * hh, p)
  let x3 = mod_pos(r * r - hhh - @bigint.BigInt::from_int(2) * v, p)
  let y3 = mod_pos(r * (v - x3) - s1 * hhh, p)
  let z3 = mod_pos(h * p1.z * p2.z, p)
  { x: x3, y: y3, z: z3 }
}

fn p256_mul(pp : P256Params, pt : P256Jac, k : @bigint.BigInt) -> P256Jac {
  let mut acc = p256_inf()
  let bits = k.bit_length()
  for i = bits - 1; i >= 0; i = i - 1 {
    acc = p256_dbl(pp, acc)
    if ((k >> i).land(@bigint.BigInt::from_int(1))).compare_int(0) != 0 {
      acc = p256_add(pp, acc, pt)
    }
  }
  acc
}

fn p256_to_affine_x(pp : P256Params, pt : P256Jac) -> @bigint.BigInt {
  let zinv = mod_inv(pt.z, pp.p)
  let zinv2 = mod_pos(zinv * zinv, pp.p)
  mod_pos(pt.x * zinv2, pp.p)
}

fn p256_sign_det(pp : P256Params, sk : @bigint.BigInt, msg : Bytes) -> Bytes {
  let z = bigint_from_be(sha256(msg)) % pp.n
  let g : P256Jac = { x: pp.gx, y: pp.gy, z: @bigint.BigInt::from_int(1) }
  // Deterministic nonce derived from SHA-256(sk || msg)
  let buf = Buffer()
  buf.write_bytesview(bigint_to_be32(sk))
  buf.write_bytesview(msg)
  let k = mod_pos(bigint_from_be(sha256(buf.to_bytes())), pp.n - @bigint.BigInt::from_int(1)) + @bigint.BigInt::from_int(1)
  let r_pt = p256_mul(pp, g, k)
  let r = p256_to_affine_x(pp, r_pt) % pp.n
  let k_inv = mod_inv(k, pp.n)
  let s = mod_pos(k_inv * (z + r * sk), pp.n)
  let out = Buffer()
  out.write_bytesview(bigint_to_be32(r))
  out.write_bytesview(bigint_to_be32(s))
  out.to_bytes()
}

fn p256_verify(pp : P256Params, pk_x : @bigint.BigInt, pk_y : @bigint.BigInt, msg : Bytes, sig : Bytes) -> Bool {
  if sig.length() != 64 { return false }
  // Check public key is on curve: y^2 == x^3 - 3x + b (mod p)
  let lhs = mod_pos(pk_y * pk_y, pp.p)
  let rhs = mod_pos(pk_x * pk_x * pk_x - @bigint.BigInt::from_int(3) * pk_x + pp.b, pp.p)
  if lhs != rhs { return false }

  let r = bigint_from_be(sig[0:32].to_owned())
  let s = bigint_from_be(sig[32:64].to_owned())
  if r.compare_int(1) < 0 || r.compare(pp.n) >= 0 { return false }
  if s.compare_int(1) < 0 || s.compare(pp.n) >= 0 { return false }

  let z = bigint_from_be(sha256(msg)) % pp.n
  let w = mod_inv(s, pp.n)
  let u1 = mod_pos(z * w, pp.n)
  let u2 = mod_pos(r * w, pp.n)

  let g : P256Jac = { x: pp.gx, y: pp.gy, z: @bigint.BigInt::from_int(1) }
  let q : P256Jac = { x: pk_x, y: pk_y, z: @bigint.BigInt::from_int(1) }
  let res = p256_add(pp, p256_mul(pp, g, u1), p256_mul(pp, q, u2))
  if res.z.is_zero() { return false }
  let x_res = p256_to_affine_x(pp, res) % pp.n
  x_res == r
}

// ============================================================================
// RFC 8032 Ed25519 (EdDSA, COSE alg = -8)
// ============================================================================

priv struct EdParams {
  p : @bigint.BigInt
  l : @bigint.BigInt
  d : @bigint.BigInt
  sqrt_m1 : @bigint.BigInt
  bx : @bigint.BigInt
  by : @bigint.BigInt
}

priv struct EdPoint {
  x : @bigint.BigInt
  y : @bigint.BigInt
  z : @bigint.BigInt
  t : @bigint.BigInt
}

fn ed_params() -> EdParams {
  let p = (@bigint.BigInt::from_int(1) << 255) - @bigint.BigInt::from_int(19)
  let l = (@bigint.BigInt::from_int(1) << 252) +
    bigint_from_be(b"\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x14\xde\xf9\xde\xa2\xf7\x9c\xd6\x58\x12\x63\x1a\x5c\xf5\xd3\xed")
  let d = mod_pos(@bigint.BigInt::from_int(-121665) * mod_inv(@bigint.BigInt::from_int(121666), p), p)
  let sqrt_m1 = @bigint.BigInt::from_int(2).pow((p - @bigint.BigInt::from_int(1)) / @bigint.BigInt::from_int(4), modulus=p)
  let by = mod_pos(@bigint.BigInt::from_int(4) * mod_inv(@bigint.BigInt::from_int(5), p), p)
  // x^2 = (y^2 - 1) / (d*y^2 + 1) mod p
  let y2 = mod_pos(by * by, p)
  let x2 = mod_pos((y2 - @bigint.BigInt::from_int(1)) * mod_inv(d * y2 + @bigint.BigInt::from_int(1), p), p)
  let mut bx = x2.pow((p + @bigint.BigInt::from_int(3)) / @bigint.BigInt::from_int(8), modulus=p)
  if mod_pos(bx * bx, p) != x2 {
    bx = mod_pos(bx * sqrt_m1, p)
  }
  if (bx % @bigint.BigInt::from_int(2)).compare_int(0) != 0 {
    bx = p - bx
  }
  { p, l, d, sqrt_m1, bx, by }
}

fn ed_id() -> EdPoint {
  {
    x: @bigint.BigInt::from_int(0),
    y: @bigint.BigInt::from_int(1),
    z: @bigint.BigInt::from_int(1),
    t: @bigint.BigInt::from_int(0),
  }
}

fn ed_base(ep : EdParams) -> EdPoint {
  { x: ep.bx, y: ep.by, z: @bigint.BigInt::from_int(1), t: mod_pos(ep.bx * ep.by, ep.p) }
}

fn ed_add(ep : EdParams, p1 : EdPoint, p2 : EdPoint) -> EdPoint {
  let p = ep.p
  let a = mod_pos((p1.y - p1.x) * (p2.y - p2.x), p)
  let b = mod_pos((p1.y + p1.x) * (p2.y + p2.x), p)
  let c = mod_pos(@bigint.BigInt::from_int(2) * ep.d * p1.t * p2.t, p)
  let d = mod_pos(@bigint.BigInt::from_int(2) * p1.z * p2.z, p)
  let e = mod_pos(b - a, p)
  let f = mod_pos(d - c, p)
  let g = mod_pos(d + c, p)
  let h = mod_pos(b + a, p)
  {
    x: mod_pos(e * f, p),
    y: mod_pos(g * h, p),
    z: mod_pos(f * g, p),
    t: mod_pos(e * h, p),
  }
}

fn ed_mul(ep : EdParams, pt : EdPoint, k : @bigint.BigInt) -> EdPoint {
  let mut acc = ed_id()
  let mut cur = pt
  let bits = k.bit_length()
  for i = 0; i < bits; i = i + 1 {
    if ((k >> i).land(@bigint.BigInt::from_int(1))).compare_int(0) != 0 {
      acc = ed_add(ep, acc, cur)
    }
    cur = ed_add(ep, cur, cur)
  }
  acc
}

fn ed_encode(ep : EdParams, pt : EdPoint) -> Bytes {
  let zinv = mod_inv(pt.z, ep.p)
  let x = mod_pos(pt.x * zinv, ep.p)
  let y = mod_pos(pt.y * zinv, ep.p)
  let le = bigint_to_le32(y)
  let arr = FixedArray::makei(32, fn(i) { le[i] })
  if (x % @bigint.BigInt::from_int(2)).compare_int(0) != 0 {
    arr[31] = (arr[31].to_int() | 0x80).to_byte()
  }
  Bytes::from_array(arr)
}

fn ed_decode(ep : EdParams, b : Bytes) -> EdPoint? {
  if b.length() != 32 { return None }
  let sign = (b[31].to_int() >> 7) & 1
  let arr = FixedArray::makei(32, fn(i) { b[i] })
  arr[31] = (arr[31].to_int() & 0x7F).to_byte()
  let y = bigint_from_le(Bytes::from_array(arr))
  if y.compare(ep.p) >= 0 { return None }

  let p = ep.p
  let y2 = mod_pos(y * y, p)
  let u = mod_pos(y2 - @bigint.BigInt::from_int(1), p)
  let v = mod_pos(ep.d * y2 + @bigint.BigInt::from_int(1), p)
  let v3 = mod_pos(v * v * v, p)
  let v7 = mod_pos(v3 * v3 * v, p)
  let mut x = mod_pos(u * v3 * mod_pos(u * v7, p).pow((p - @bigint.BigInt::from_int(5)) / @bigint.BigInt::from_int(8), modulus=p), p)
  let vx2 = mod_pos(v * x * x, p)
  if vx2 != u {
    if vx2 == mod_pos(-u, p) {
      x = mod_pos(x * ep.sqrt_m1, p)
    } else {
      return None
    }
  }
  if x.is_zero() && sign == 1 { return None }
  if (x % @bigint.BigInt::from_int(2)).to_int() != sign {
    x = p - x
  }
  Some({ x, y, z: @bigint.BigInt::from_int(1), t: mod_pos(x * y, p) })
}

fn ed_clamp_scalar(h32 : Bytes) -> @bigint.BigInt {
  let a = FixedArray::makei(32, fn(i) { h32[i] })
  a[0] = (a[0].to_int() & 248).to_byte()
  a[31] = ((a[31].to_int() & 127) | 64).to_byte()
  bigint_from_le(Bytes::from_array(a))
}

fn ed25519_derive_pk(ep : EdParams, seed32 : Bytes) -> (Bytes, @bigint.BigInt, Bytes) {
  let h = sha512(seed32)
  let a = ed_clamp_scalar(h[0:32].to_owned())
  let prefix = h[32:64].to_owned()
  let pk_pt = ed_mul(ep, ed_base(ep), a)
  (ed_encode(ep, pk_pt), a, prefix)
}

fn ed25519_sign(ep : EdParams, seed32 : Bytes, msg : Bytes) -> Bytes {
  let (pk_bytes, a, prefix) = ed25519_derive_pk(ep, seed32)
  let rb = Buffer()
  rb.write_bytesview(prefix)
  rb.write_bytesview(msg)
  let r = bigint_from_le(sha512(rb.to_bytes())) % ep.l
  let r_bytes = ed_encode(ep, ed_mul(ep, ed_base(ep), r))

  let kb = Buffer()
  kb.write_bytesview(r_bytes)
  kb.write_bytesview(pk_bytes)
  kb.write_bytesview(msg)
  let k = bigint_from_le(sha512(kb.to_bytes())) % ep.l
  let s = mod_pos(r + k * a, ep.l)

  let out = Buffer()
  out.write_bytesview(r_bytes)
  out.write_bytesview(bigint_to_le32(s))
  out.to_bytes()
}

fn ed25519_verify(ep : EdParams, pk_bytes : Bytes, msg : Bytes, sig : Bytes) -> Bool {
  if sig.length() != 64 || pk_bytes.length() != 32 { return false }
  let a_pt = match ed_decode(ep, pk_bytes) {
    Some(pt) => pt
    None => return false
  }
  let r_bytes = sig[0:32].to_owned()
  let r_pt = match ed_decode(ep, r_bytes) {
    Some(pt) => pt
    None => return false
  }
  let s = bigint_from_le(sig[32:64].to_owned())
  if s.compare(ep.l) >= 0 { return false }

  let kb = Buffer()
  kb.write_bytesview(r_bytes)
  kb.write_bytesview(pk_bytes)
  kb.write_bytesview(msg)
  let k = bigint_from_le(sha512(kb.to_bytes())) % ep.l

  let lhs = ed_mul(ep, ed_base(ep), s)
  let rhs = ed_add(ep, r_pt, ed_mul(ep, a_pt, k))
  ed_encode(ep, lhs) == ed_encode(ep, rhs)
}
