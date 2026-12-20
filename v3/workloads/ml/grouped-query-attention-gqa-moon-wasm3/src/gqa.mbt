pub struct GqaConfig {
  num_q_heads : Int
  num_kv_heads : Int
  group_size : Int
  head_dim : Int
  cache_cap : Int
  prefill_len : Int
  decode_steps : Int
}

/// Apply Rotary Position Embedding (RoPE) in-place across [num_heads, head_dim].
pub fn apply_rope_heads(
  buf : FixedArray[Double],
  num_heads : Int,
  head_dim : Int,
  pos : Int,
  cos_tab : FixedArray[Double],
  sin_tab : FixedArray[Double],
  max_pos : Int,
) -> Unit {
  let half = head_dim / 2
  let p_idx = pos % max_pos
  let tab_off = p_idx * half
  for h = 0; h < num_heads; h = h + 1 {
    let base = h * head_dim
    for i = 0; i < half; i = i + 1 {
      let c = cos_tab[tab_off + i]
      let s = sin_tab[tab_off + i]
      let x0 = buf[base + 2 * i]
      let x1 = buf[base + 2 * i + 1]
      buf[base + 2 * i] = x0 * c - x1 * s
      buf[base + 2 * i + 1] = x0 * s + x1 * c
    }
  }
}

pub fn build_rope_tables(max_pos : Int, head_dim : Int) -> (FixedArray[Double], FixedArray[Double]) {
  let half = head_dim / 2
  let cos_tab = FixedArray::make(max_pos * half, 1.0)
  let sin_tab = FixedArray::make(max_pos * half, 0.0)
  let inv_freqs = FixedArray::make(half, 0.0)
  for i = 0; i < half; i = i + 1 {
    let exp_arg = (-2.0 * i.to_double()) / head_dim.to_double()
    inv_freqs[i] = @math.pow(10000.0, exp_arg)
  }
  for pos = 0; pos < max_pos; pos = pos + 1 {
    let off = pos * half
    let pf = pos.to_double()
    for i = 0; i < half; i = i + 1 {
      let ang = pf * inv_freqs[i]
      cos_tab[off + i] = @math.cos(ang)
      sin_tab[off + i] = @math.sin(ang)
    }
  }
  (cos_tab, sin_tab)
}

/// Multi-query broadcast GQA decode step:
/// Reads each cached K/V vector ONCE per KV head and broadcasts across all 4 query heads
/// in the group using fused 4-way online softmax rescaling.
pub fn gqa_broadcast_decode(
  q_heads : FixedArray[Double],
  kv_cache : KVCacheRing,
  out_heads : FixedArray[Double],
  cfg : GqaConfig,
  scale : Double,
  o_scratch : FixedArray[Double],
) -> Unit {
  let d = cfg.head_dim
  let valid = kv_cache.valid_len
  let gsz = cfg.group_size // 4 query heads per KV head

  for kvh = 0; kvh < cfg.num_kv_heads; kvh = kvh + 1 {
    let q_h0 = kvh * gsz
    let q0_off = (q_h0 + 0) * d
    let q1_off = (q_h0 + 1) * d
    let q2_off = (q_h0 + 2) * d
    let q3_off = (q_h0 + 3) * d

    // Clear 4 group output accumulators in scratch [4 * d]
    for j = 0; j < 4 * d; j = j + 1 {
      o_scratch[j] = 0.0
    }

    let mut m0 = -1.0e30
    let mut m1 = -1.0e30
    let mut m2 = -1.0e30
    let mut m3 = -1.0e30

    let mut l0 = 0.0
    let mut l1 = 0.0
    let mut l2 = 0.0
    let mut l3 = 0.0

    for slot = 0; slot < valid; slot = slot + 1 {
      let kv_off = kv_cache.slot_offset(kvh, slot)

      // Single pass over K[kvh, slot] computing 4 query-head dot products simultaneously
      let mut dot0 = 0.0
      let mut dot1 = 0.0
      let mut dot2 = 0.0
      let mut dot3 = 0.0
      for j = 0; j < d; j = j + 1 {
        let kj = kv_cache.k_buf[kv_off + j]
        dot0 = dot0 + q_heads[q0_off + j] * kj
        dot1 = dot1 + q_heads[q1_off + j] * kj
        dot2 = dot2 + q_heads[q2_off + j] * kj
        dot3 = dot3 + q_heads[q3_off + j] * kj
      }

      let s0 = dot0 * scale
      let s1 = dot1 * scale
      let s2 = dot2 * scale
      let s3 = dot3 * scale

      let nm0 = if s0 > m0 { s0 } else { m0 }
      let nm1 = if s1 > m1 { s1 } else { m1 }
      let nm2 = if s2 > m2 { s2 } else { m2 }
      let nm3 = if s3 > m3 { s3 } else { m3 }

      let a0 = if m0 <= -1.0e20 { 0.0 } else { @math.exp(m0 - nm0) }
      let a1 = if m1 <= -1.0e20 { 0.0 } else { @math.exp(m1 - nm1) }
      let a2 = if m2 <= -1.0e20 { 0.0 } else { @math.exp(m2 - nm2) }
      let a3 = if m3 <= -1.0e20 { 0.0 } else { @math.exp(m3 - nm3) }

      let p0 = @math.exp(s0 - nm0)
      let p1 = @math.exp(s1 - nm1)
      let p2 = @math.exp(s2 - nm2)
      let p3 = @math.exp(s3 - nm3)

      l0 = l0 * a0 + p0
      l1 = l1 * a1 + p1
      l2 = l2 * a2 + p2
      l3 = l3 * a3 + p3

      m0 = nm0
      m1 = nm1
      m2 = nm2
      m3 = nm3

      // Single pass over V[kvh, slot] updating all 4 query head accumulators
      let o0_base = 0
      let o1_base = d
      let o2_base = 2 * d
      let o3_base = 3 * d
      for j = 0; j < d; j = j + 1 {
        let vj = kv_cache.v_buf[kv_off + j]
        o_scratch[o0_base + j] = o_scratch[o0_base + j] * a0 + p0 * vj
        o_scratch[o1_base + j] = o_scratch[o1_base + j] * a1 + p1 * vj
        o_scratch[o2_base + j] = o_scratch[o2_base + j] * a2 + p2 * vj
        o_scratch[o3_base + j] = o_scratch[o3_base + j] * a3 + p3 * vj
      }
    }

    let inv0 = if l0 > 0.0 { 1.0 / l0 } else { 0.0 }
    let inv1 = if l1 > 0.0 { 1.0 / l1 } else { 0.0 }
    let inv2 = if l2 > 0.0 { 1.0 / l2 } else { 0.0 }
    let inv3 = if l3 > 0.0 { 1.0 / l3 } else { 0.0 }

    for j = 0; j < d; j = j + 1 {
      out_heads[q0_off + j] = o_scratch[j] * inv0
      out_heads[q1_off + j] = o_scratch[d + j] * inv1
      out_heads[q2_off + j] = o_scratch[2 * d + j] * inv2
      out_heads[q3_off + j] = o_scratch[3 * d + j] * inv3
    }
  }
}

/// Reference scalar single-head attention check over the ring buffer to prove exactness.
pub fn verify_single_head(
  q_heads : FixedArray[Double],
  kv_cache : KVCacheRing,
  out_heads : FixedArray[Double],
  q_head : Int,
  group_size : Int,
  scale : Double,
) -> Double {
  let kvh = q_head / group_size
  let d = kv_cache.head_dim
  let valid = kv_cache.valid_len
  let q_off = q_head * d
  let scores = FixedArray::make(valid, 0.0)

  let mut max_s = -1.0e30
  for slot = 0; slot < valid; slot = slot + 1 {
    let kv_off = kv_cache.slot_offset(kvh, slot)
    let mut dot = 0.0
    for j = 0; j < d; j = j + 1 {
      dot = dot + q_heads[q_off + j] * kv_cache.k_buf[kv_off + j]
    }
    let s = dot * scale
    scores[slot] = s
    if s > max_s {
      max_s = s
    }
  }

  let mut sum_w = 0.0
  for slot = 0; slot < valid; slot = slot + 1 {
    let w = @math.exp(scores[slot] - max_s)
    scores[slot] = w
    sum_w = sum_w + w
  }

  let mut max_err = 0.0
  for j = 0; j < d; j = j + 1 {
    let mut acc = 0.0
    for slot = 0; slot < valid; slot = slot + 1 {
      let kv_off = kv_cache.slot_offset(kvh, slot)
      acc = acc + (scores[slot] / sum_w) * kv_cache.v_buf[kv_off + j]
    }
    let diff = (out_heads[q_off + j] - acc).abs()
    if diff > max_err {
      max_err = diff
    }
  }
  max_err
}
