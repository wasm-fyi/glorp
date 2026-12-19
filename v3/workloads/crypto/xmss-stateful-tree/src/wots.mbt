///|
/// RFC 8391 ADRS (32-byte address) + WOTS+ + L-tree for XMSS-SHA2_10_256.
/// Parameters: n = 32, w = 16, len1 = 64, len2 = 3, len = 67, h = 10.
pub let xm_n : Int = 32

///|
pub let wots_w : Int = 16

///|
pub let wots_len1 : Int = 64

///|
pub let wots_len2 : Int = 3

///|
pub let wots_len : Int = 67

///|
pub let xmss_h : Int = 10

///|
pub let xmss_leaves : Int = 1024

///|
pub struct Adrs {
  words : FixedArray[UInt]
}

///|
pub fn Adrs::new() -> Adrs {
  { words: FixedArray::make(8, 0U) }
}

///|
pub fn Adrs::set_type(self : Adrs, t : UInt) -> Unit {
  self.words[3] = t
  self.words[4] = 0U
  self.words[5] = 0U
  self.words[6] = 0U
  self.words[7] = 0U
}

///|
pub fn Adrs::set_ots(self : Adrs, idx : UInt) -> Unit {
  self.words[4] = idx
}

///|
pub fn Adrs::set_ltree(self : Adrs, idx : UInt) -> Unit {
  self.words[4] = idx
}

///|
pub fn Adrs::set_chain(self : Adrs, c : UInt) -> Unit {
  self.words[5] = c
}

///|
pub fn Adrs::set_hash(self : Adrs, h : UInt) -> Unit {
  self.words[6] = h
}

///|
pub fn Adrs::set_tree_height(self : Adrs, h : UInt) -> Unit {
  self.words[5] = h
}

///|
pub fn Adrs::set_tree_index(self : Adrs, idx : UInt) -> Unit {
  self.words[6] = idx
}

///|
pub fn Adrs::set_key_and_mask(self : Adrs, km : UInt) -> Unit {
  self.words[7] = km
}

///|
fn write_adrs(dst : FixedArray[Byte], off : Int, adrs : Adrs) -> Unit {
  for i = 0; i < 8; i = i + 1 {
    let w = adrs.words[i]
    let p = off + i * 4
    dst[p] = ((w >> 24) & 0xffU).to_byte()
    dst[p + 1] = ((w >> 16) & 0xffU).to_byte()
    dst[p + 2] = ((w >> 8) & 0xffU).to_byte()
    dst[p + 3] = (w & 0xffU).to_byte()
  }
}

///|
fn set_domain_tag(buf : FixedArray[Byte], tag : Int) -> Unit {
  for i = 0; i < 31; i = i + 1 {
    buf[i] = b'\x00'
  }
  buf[31] = tag.to_byte()
}

///|
/// RFC 8391 PRF(key, adrs) -> out[out_off..out_off+32] (tag = 3)
pub fn xmss_prf(
  ctx : Sha256Ctx,
  key : FixedArray[Byte],
  adrs : Adrs,
  out : FixedArray[Byte],
  out_off : Int,
) -> Unit {
  set_domain_tag(ctx.buf, 3)
  for i = 0; i < 32; i = i + 1 {
    ctx.buf[32 + i] = key[i]
  }
  write_adrs(ctx.buf, 64, adrs)
  ctx.hash96(out, out_off)
}

///|
/// RFC 8391 PRF_keygen(sk_seed, pub_seed, adrs) -> out (tag = 4, 128-byte input)
pub fn xmss_prf_keygen(
  ctx : Sha256Ctx,
  sk_seed : FixedArray[Byte],
  pub_seed : FixedArray[Byte],
  adrs : Adrs,
  out : FixedArray[Byte],
  out_off : Int,
) -> Unit {
  set_domain_tag(ctx.buf, 4)
  for i = 0; i < 32; i = i + 1 {
    ctx.buf[32 + i] = sk_seed[i]
    ctx.buf[64 + i] = pub_seed[i]
  }
  write_adrs(ctx.buf, 96, adrs)
  ctx.hash128(out, out_off)
}

///|
/// RFC 8391 keyed hash F(key, x) = SHA256(0^31||0 || key || x)
fn xmss_f(
  ctx : Sha256Ctx,
  pub_seed : FixedArray[Byte],
  adrs : Adrs,
  x_buf : FixedArray[Byte],
  x_off : Int,
  tmp_key : FixedArray[Byte],
  tmp_mask : FixedArray[Byte],
  out : FixedArray[Byte],
  out_off : Int,
) -> Unit {
  adrs.set_key_and_mask(0U)
  xmss_prf(ctx, pub_seed, adrs, tmp_key, 0)
  adrs.set_key_and_mask(1U)
  xmss_prf(ctx, pub_seed, adrs, tmp_mask, 0)
  set_domain_tag(ctx.buf, 0)
  for i = 0; i < 32; i = i + 1 {
    ctx.buf[32 + i] = tmp_key[i]
    ctx.buf[64 + i] = (x_buf[x_off + i].to_int() ^ tmp_mask[i].to_int()).to_byte()
  }
  ctx.hash96(out, out_off)
}

///|
/// RFC 8391 randomized tree hash RAND_HASH(LEFT, RIGHT, pub_seed, adrs)
pub fn rand_hash(
  ctx : Sha256Ctx,
  left : FixedArray[Byte],
  left_off : Int,
  right : FixedArray[Byte],
  right_off : Int,
  pub_seed : FixedArray[Byte],
  adrs : Adrs,
  tmp_key : FixedArray[Byte],
  tmp_m0 : FixedArray[Byte],
  tmp_m1 : FixedArray[Byte],
  out : FixedArray[Byte],
  out_off : Int,
) -> Unit {
  adrs.set_key_and_mask(0U)
  xmss_prf(ctx, pub_seed, adrs, tmp_key, 0)
  adrs.set_key_and_mask(1U)
  xmss_prf(ctx, pub_seed, adrs, tmp_m0, 0)
  adrs.set_key_and_mask(2U)
  xmss_prf(ctx, pub_seed, adrs, tmp_m1, 0)
  set_domain_tag(ctx.buf, 1)
  for i = 0; i < 32; i = i + 1 {
    ctx.buf[32 + i] = tmp_key[i]
    ctx.buf[64 + i] = (left[left_off + i].to_int() ^ tmp_m0[i].to_int()).to_byte()
    ctx.buf[96 + i] = (right[right_off + i].to_int() ^ tmp_m1[i].to_int()).to_byte()
  }
  ctx.hash128(out, out_off)
}

///|
fn wots_chain(
  ctx : Sha256Ctx,
  buf : FixedArray[Byte],
  off : Int,
  start : Int,
  steps : Int,
  pub_seed : FixedArray[Byte],
  adrs : Adrs,
  tmp_key : FixedArray[Byte],
  tmp_mask : FixedArray[Byte],
) -> Unit {
  for s = start; s < start + steps; s = s + 1 {
    adrs.set_hash(s.reinterpret_as_uint())
    xmss_f(ctx, pub_seed, adrs, buf, off, tmp_key, tmp_mask, buf, off)
  }
}

///|
fn wots_msg_lengths(msg32 : FixedArray[Byte]) -> FixedArray[Int] {
  let lens = FixedArray::make(wots_len, 0)
  let mut csum = 0
  for i = 0; i < 32; i = i + 1 {
    let b = msg32[i].to_int()
    let hi = (b >> 4) & 0x0f
    let lo = b & 0x0f
    lens[i * 2] = hi
    lens[i * 2 + 1] = lo
    csum += (15 - hi) + (15 - lo)
  }
  lens[64] = (csum >> 8) & 0x0f
  lens[65] = (csum >> 4) & 0x0f
  lens[66] = csum & 0x0f
  lens
}

///|
pub struct WotsScratch {
  pk : FixedArray[Byte]
  k0 : FixedArray[Byte]
  m0 : FixedArray[Byte]
  m1 : FixedArray[Byte]
}

///|
pub fn WotsScratch::new() -> WotsScratch {
  {
    pk: FixedArray::make(wots_len * xm_n, b'\x00'),
    k0: FixedArray::make(32, b'\x00'),
    m0: FixedArray::make(32, b'\x00'),
    m1: FixedArray::make(32, b'\x00'),
  }
}

///|
pub fn gen_leaf_wots(
  ctx : Sha256Ctx,
  sc : WotsScratch,
  sk_seed : FixedArray[Byte],
  pub_seed : FixedArray[Byte],
  leaf_idx : Int,
  out_leaf : FixedArray[Byte],
  out_off : Int,
) -> Unit {
  let ots_adrs = Adrs::new()
  ots_adrs.set_type(0U)
  ots_adrs.set_ots(leaf_idx.reinterpret_as_uint())

  for i = 0; i < wots_len; i = i + 1 {
    ots_adrs.set_chain(i.reinterpret_as_uint())
    ots_adrs.set_hash(0U)
    ots_adrs.set_key_and_mask(0U)
    xmss_prf_keygen(ctx, sk_seed, pub_seed, ots_adrs, sc.pk, i * 32)
    wots_chain(ctx, sc.pk, i * 32, 0, 15, pub_seed, ots_adrs, sc.k0, sc.m0)
  }

  let l_adrs = Adrs::new()
  l_adrs.set_type(1U)
  l_adrs.set_ltree(leaf_idx.reinterpret_as_uint())
  ltree_compress(ctx, sc, sc.pk, pub_seed, l_adrs, out_leaf, out_off)
}

///|
pub fn ltree_compress(
  ctx : Sha256Ctx,
  sc : WotsScratch,
  nodes : FixedArray[Byte],
  pub_seed : FixedArray[Byte],
  adrs : Adrs,
  out : FixedArray[Byte],
  out_off : Int,
) -> Unit {
  let mut l = wots_len
  let mut height = 0U
  while l > 1 {
    let parent_nodes = l >> 1
    adrs.set_tree_height(height)
    for i = 0; i < parent_nodes; i = i + 1 {
      adrs.set_tree_index(i.reinterpret_as_uint())
      rand_hash(
        ctx,
        nodes, i * 64,
        nodes, i * 64 + 32,
        pub_seed,
        adrs,
        sc.k0, sc.m0, sc.m1,
        nodes, i * 32,
      )
    }
    if (l & 1) != 0 {
      for k = 0; k < 32; k = k + 1 {
        nodes[parent_nodes * 32 + k] = nodes[(l - 1) * 32 + k]
      }
      l = parent_nodes + 1
    } else {
      l = parent_nodes
    }
    height += 1U
  }
  for k = 0; k < 32; k = k + 1 {
    out[out_off + k] = nodes[k]
  }
}

///|
pub fn wots_sign(
  ctx : Sha256Ctx,
  sc : WotsScratch,
  msg32 : FixedArray[Byte],
  sk_seed : FixedArray[Byte],
  pub_seed : FixedArray[Byte],
  leaf_idx : Int,
) -> FixedArray[Byte] {
  let lengths = wots_msg_lengths(msg32)
  let sig = FixedArray::make(wots_len * xm_n, b'\x00')
  let adrs = Adrs::new()
  adrs.set_type(0U)
  adrs.set_ots(leaf_idx.reinterpret_as_uint())
  for i = 0; i < wots_len; i = i + 1 {
    adrs.set_chain(i.reinterpret_as_uint())
    adrs.set_hash(0U)
    adrs.set_key_and_mask(0U)
    xmss_prf_keygen(ctx, sk_seed, pub_seed, adrs, sig, i * 32)
    wots_chain(ctx, sig, i * 32, 0, lengths[i], pub_seed, adrs, sc.k0, sc.m0)
  }
  sig
}

///|
pub fn wots_pk_from_sig(
  ctx : Sha256Ctx,
  sc : WotsScratch,
  sig : FixedArray[Byte],
  msg32 : FixedArray[Byte],
  pub_seed : FixedArray[Byte],
  leaf_idx : Int,
) -> FixedArray[Byte] {
  let lengths = wots_msg_lengths(msg32)
  let pk = FixedArray::make(wots_len * xm_n, b'\x00')
  for i = 0; i < wots_len * xm_n; i = i + 1 {
    pk[i] = sig[i]
  }
  let adrs = Adrs::new()
  adrs.set_type(0U)
  adrs.set_ots(leaf_idx.reinterpret_as_uint())
  for i = 0; i < wots_len; i = i + 1 {
    adrs.set_chain(i.reinterpret_as_uint())
    wots_chain(ctx, pk, i * 32, lengths[i], 15 - lengths[i], pub_seed, adrs, sc.k0, sc.m0)
  }
  pk
}
