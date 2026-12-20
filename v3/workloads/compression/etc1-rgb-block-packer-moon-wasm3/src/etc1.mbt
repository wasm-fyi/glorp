priv struct SubblockFit {
  table : Int
  err : Int
  selectors : FixedArray[Int]
}

priv struct BlockCandidate {
  high : UInt
  low : UInt
  err : Int
}

fn compute_subblock_avg(
  block_rgb : FixedArray[Int],
  indices : FixedArray[Int]
) -> (Int, Int, Int) {
  let mut sr = 0
  let mut sg = 0
  let mut sb = 0
  for i = 0; i < 8; i = i + 1 {
    let p = indices[i] * 3
    sr = sr + block_rgb[p]
    sg = sg + block_rgb[p + 1]
    sb = sb + block_rgb[p + 2]
  }
  ((sr + 4) >> 3, (sg + 4) >> 3, (sb + 4) >> 3)
}

fn find_best_table_for_base(
  block_rgb : FixedArray[Int],
  indices : FixedArray[Int],
  base_r : Int,
  base_g : Int,
  base_b : Int
) -> SubblockFit {
  let mut best_table = 0
  let mut best_err = 0x7FFFFFFF
  let best_sel : FixedArray[Int] = FixedArray::make(8, 0)
  let cur_sel : FixedArray[Int] = FixedArray::make(8, 0)

  for t = 0; t < 8; t = t + 1 {
    let mods = etc1_modifiers[t]
    let mut total_err = 0
    for i = 0; i < 8; i = i + 1 {
      let p = indices[i] * 3
      let pr = block_rgb[p]
      let pg = block_rgb[p + 1]
      let pb = block_rgb[p + 2]

      let mut px_best_err = 0x7FFFFFFF
      let mut px_best_sel = 0
      for s = 0; s < 4; s = s + 1 {
        let delta = mods[selector_to_mod_idx[s]]
        let rr = clamp_u8(base_r + delta) - pr
        let gg = clamp_u8(base_g + delta) - pg
        let bb = clamp_u8(base_b + delta) - pb
        let e = rr * rr + gg * gg + bb * bb
        if e < px_best_err {
          px_best_err = e
          px_best_sel = s
        }
      }
      cur_sel[i] = px_best_sel
      total_err = total_err + px_best_err
      if total_err >= best_err {
        break
      }
    }
    if total_err < best_err {
      best_err = total_err
      best_table = t
      cur_sel.blit_to(best_sel, len=8)
    }
  }
  { table: best_table, err: best_err, selectors: best_sel }
}

fn pack_selectors(
  idx0 : FixedArray[Int],
  sel0 : FixedArray[Int],
  idx1 : FixedArray[Int],
  sel1 : FixedArray[Int]
) -> UInt {
  let mut msb = 0U
  let mut lsb = 0U
  for i = 0; i < 8; i = i + 1 {
    let p0 = idx0[i]
    let s0 = sel0[i].reinterpret_as_uint()
    msb = msb | (((s0 >> 1) & 1U) << p0)
    lsb = lsb | ((s0 & 1U) << p0)

    let p1 = idx1[i]
    let s1 = sel1[i].reinterpret_as_uint()
    msb = msb | (((s1 >> 1) & 1U) << p1)
    lsb = lsb | ((s1 & 1U) << p1)
  }
  (msb << 16) | lsb
}

fn try_individual_mode(
  block_rgb : FixedArray[Int],
  idx0 : FixedArray[Int],
  idx1 : FixedArray[Int],
  flip : Int
) -> BlockCandidate {
  let (ar0, ag0, ab0) = compute_subblock_avg(block_rgb, idx0)
  let (ar1, ag1, ab1) = compute_subblock_avg(block_rgb, idx1)

  let r0_4 = quantize_8to4(ar0)
  let g0_4 = quantize_8to4(ag0)
  let b0_4 = quantize_8to4(ab0)

  let r1_4 = quantize_8to4(ar1)
  let g1_4 = quantize_8to4(ag1)
  let b1_4 = quantize_8to4(ab1)

  let fit0 = find_best_table_for_base(
    block_rgb,
    idx0,
    extend_4to8(r0_4),
    extend_4to8(g0_4),
    extend_4to8(b0_4),
  )
  let fit1 = find_best_table_for_base(
    block_rgb,
    idx1,
    extend_4to8(r1_4),
    extend_4to8(g1_4),
    extend_4to8(b1_4),
  )

  let r_byte = ((r0_4 << 4) | r1_4).reinterpret_as_uint()
  let g_byte = ((g0_4 << 4) | g1_4).reinterpret_as_uint()
  let b_byte = ((b0_4 << 4) | b1_4).reinterpret_as_uint()
  let ctrl = ((fit0.table << 5) | (fit1.table << 2) | flip).reinterpret_as_uint()
  let high = (r_byte << 24) | (g_byte << 16) | (b_byte << 8) | ctrl
  let low = pack_selectors(idx0, fit0.selectors, idx1, fit1.selectors)
  { high, low, err: fit0.err + fit1.err }
}

fn try_differential_mode(
  block_rgb : FixedArray[Int],
  idx0 : FixedArray[Int],
  idx1 : FixedArray[Int],
  flip : Int
) -> BlockCandidate {
  let (ar0, ag0, ab0) = compute_subblock_avg(block_rgb, idx0)
  let (ar1, ag1, ab1) = compute_subblock_avg(block_rgb, idx1)

  let r0_5 = quantize_8to5(ar0)
  let g0_5 = quantize_8to5(ag0)
  let b0_5 = quantize_8to5(ab0)

  let r1_5 = quantize_8to5(ar1)
  let g1_5 = quantize_8to5(ag1)
  let b1_5 = quantize_8to5(ab1)

  let dr = clamp_range(r1_5 - r0_5, -4, 3)
  let dg = clamp_range(g1_5 - g0_5, -4, 3)
  let db = clamp_range(b1_5 - b0_5, -4, 3)

  let eff_r1 = clamp_range(r0_5 + dr, 0, 31)
  let eff_g1 = clamp_range(g0_5 + dg, 0, 31)
  let eff_b1 = clamp_range(b0_5 + db, 0, 31)

  // Re-adjust 3-bit signed delta after clamping
  let cdr = eff_r1 - r0_5
  let cdg = eff_g1 - g0_5
  let cdb = eff_b1 - b0_5

  let fit0 = find_best_table_for_base(
    block_rgb,
    idx0,
    extend_5to8(r0_5),
    extend_5to8(g0_5),
    extend_5to8(b0_5),
  )
  let fit1 = find_best_table_for_base(
    block_rgb,
    idx1,
    extend_5to8(eff_r1),
    extend_5to8(eff_g1),
    extend_5to8(eff_b1),
  )

  let r_byte = ((r0_5 << 3) | (cdr & 7)).reinterpret_as_uint()
  let g_byte = ((g0_5 << 3) | (cdg & 7)).reinterpret_as_uint()
  let b_byte = ((b0_5 << 3) | (cdb & 7)).reinterpret_as_uint()
  let ctrl = ((fit0.table << 5) | (fit1.table << 2) | 2 | flip).reinterpret_as_uint()
  let high = (r_byte << 24) | (g_byte << 16) | (b_byte << 8) | ctrl
  let low = pack_selectors(idx0, fit0.selectors, idx1, fit1.selectors)
  { high, low, err: fit0.err + fit1.err }
}

fn pack_etc1_block(block_rgb : FixedArray[Int]) -> (UInt, UInt, Int) {
  let c0 = try_individual_mode(block_rgb, subblock_flip0_s0, subblock_flip0_s1, 0)
  let c1 = try_individual_mode(block_rgb, subblock_flip1_s0, subblock_flip1_s1, 1)
  let c2 = try_differential_mode(block_rgb, subblock_flip0_s0, subblock_flip0_s1, 0)
  let c3 = try_differential_mode(block_rgb, subblock_flip1_s0, subblock_flip1_s1, 1)

  let mut best = c0
  if c1.err < best.err {
    best = c1
  }
  if c2.err < best.err {
    best = c2
  }
  if c3.err < best.err {
    best = c3
  }
  (best.high, best.low, best.err)
}

fn sign_extend_3bit(v : Int) -> Int {
  if (v & 4) != 0 {
    v - 8
  } else {
    v
  }
}

fn decode_etc1_block(
  high : UInt,
  low : UInt,
  out_rgb : FixedArray[Int]
) -> Unit {
  let r_byte = ((high >> 24) & 0xFFU).reinterpret_as_int()
  let g_byte = ((high >> 16) & 0xFFU).reinterpret_as_int()
  let b_byte = ((high >> 8) & 0xFFU).reinterpret_as_int()
  let ctrl = (high & 0xFFU).reinterpret_as_int()

  let table0 = (ctrl >> 5) & 7
  let table1 = (ctrl >> 2) & 7
  let diff = (ctrl >> 1) & 1
  let flip = ctrl & 1

  let mut r0 = 0
  let mut g0 = 0
  let mut b0 = 0
  let mut r1 = 0
  let mut g1 = 0
  let mut b1 = 0

  if diff != 0 {
    let br0 = r_byte >> 3
    let bg0 = g_byte >> 3
    let bb0 = b_byte >> 3
    let dr = sign_extend_3bit(r_byte & 7)
    let dg = sign_extend_3bit(g_byte & 7)
    let db = sign_extend_3bit(b_byte & 7)
    r0 = extend_5to8(br0)
    g0 = extend_5to8(bg0)
    b0 = extend_5to8(bb0)
    r1 = extend_5to8(clamp_range(br0 + dr, 0, 31))
    g1 = extend_5to8(clamp_range(bg0 + dg, 0, 31))
    b1 = extend_5to8(clamp_range(bb0 + db, 0, 31))
  } else {
    r0 = extend_4to8(r_byte >> 4)
    g0 = extend_4to8(g_byte >> 4)
    b0 = extend_4to8(b_byte >> 4)
    r1 = extend_4to8(r_byte & 15)
    g1 = extend_4to8(g_byte & 15)
    b1 = extend_4to8(b_byte & 15)
  }

  let msbs = (low >> 16) & 0xFFFFU
  let lsbs = low & 0xFFFFU

  for x = 0; x < 4; x = x + 1 {
    for y = 0; y < 4; y = y + 1 {
      let p = x * 4 + y
      let is_sub1 = if flip == 0 { x >= 2 } else { y >= 2 }
      let msb = ((msbs >> p) & 1U).reinterpret_as_int()
      let lsb = ((lsbs >> p) & 1U).reinterpret_as_int()
      let sel = (msb << 1) | lsb
      let mods = if is_sub1 { etc1_modifiers[table1] } else { etc1_modifiers[table0] }
      let delta = mods[selector_to_mod_idx[sel]]
      let base_r = if is_sub1 { r1 } else { r0 }
      let base_g = if is_sub1 { g1 } else { g0 }
      let base_b = if is_sub1 { b1 } else { b0 }
      let dst = p * 3
      out_rgb[dst] = clamp_u8(base_r + delta)
      out_rgb[dst + 1] = clamp_u8(base_g + delta)
      out_rgb[dst + 2] = clamp_u8(base_b + delta)
    }
  }
}
