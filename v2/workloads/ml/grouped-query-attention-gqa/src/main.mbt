fn splitmix64(state : UInt64) -> UInt64 {
  let mut z = state + 0x9e3779b97f4a7c15UL
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn fnv1a_u64(h_in : UInt64, v_in : UInt64) -> UInt64 {
  let mut h = h_in
  let mut v = v_in
  for _i = 0; _i < 8; _i = _i + 1 {
    h = (h ^ (v & 0xFFUL)) * 1099511628211UL
    v = v >> 8
  }
  h
}

fn quant_i64(x : Double) -> UInt64 {
  let scaled = x * 1000000.0
  let rounded = if scaled >= 0.0 { scaled + 0.5 } else { scaled - 0.5 }
  rounded.to_int64().reinterpret_as_uint64()
}

fn synth_token_projections(
  hidden : FixedArray[Double],
  d_model : Int,
  q_out : FixedArray[Double],
  k_out : FixedArray[Double],
  v_out : FixedArray[Double],
  q_dim : Int,
  kv_dim : Int,
  layer_seed : UInt64,
) -> Unit {
  // Deterministic structured projection simulating W_q, W_k, W_v linear layers
  let mut rng = layer_seed
  for i = 0; i < q_dim; i = i + 1 {
    let h0 = hidden[i % d_model]
    let h1 = hidden[(i * 7 + 13) % d_model]
    let h2 = hidden[(i * 17 + 31) % d_model]
    rng = splitmix64(rng)
    let w = ((rng & 0xFFFFUL).to_double() / 65536.0) * 0.4 - 0.2
    q_out[i] = 0.55 * h0 + 0.30 * h1 - 0.25 * h2 + w
  }
  for i = 0; i < kv_dim; i = i + 1 {
    let h0 = hidden[(i * 3 + 5) % d_model]
    let h1 = hidden[(i * 11 + 19) % d_model]
    rng = splitmix64(rng)
    let w = ((rng & 0xFFFFUL).to_double() / 65536.0) * 0.4 - 0.2
    k_out[i] = 0.60 * h0 - 0.35 * h1 + w
    rng = splitmix64(rng)
    let wv = ((rng & 0xFFFFUL).to_double() / 65536.0) * 0.4 - 0.2
    v_out[i] = 0.50 * h0 + 0.40 * h1 + wv
  }
}

pub fn benchmark() -> UInt64 {
  let cfg : GqaConfig = {
    num_q_heads: 16,
    num_kv_heads: 4,
    group_size: 4,
    head_dim: 64,
    cache_cap: 128,
    prefill_len: 48,
    decode_steps: 112,
  }
  let total_tokens = cfg.prefill_len + cfg.decode_steps // 160 > 128, tests ring wrap!
  let d_model = cfg.num_q_heads * cfg.head_dim // 1024
  let kv_dim = cfg.num_kv_heads * cfg.head_dim // 256
  let scale = 1.0 / cfg.head_dim.to_double().sqrt()

  let (cos_tab, sin_tab) = build_rope_tables(total_tokens, cfg.head_dim)

  // Two stacked decoder layers with independent KV ring buffers
  let kv0 = KVCacheRing::new(cfg.num_kv_heads, cfg.cache_cap, cfg.head_dim)
  let kv1 = KVCacheRing::new(cfg.num_kv_heads, cfg.cache_cap, cfg.head_dim)

  let hidden = FixedArray::make(d_model, 0.0)
  let q_buf = FixedArray::make(d_model, 0.0)
  let k_buf = FixedArray::make(kv_dim, 0.0)
  let v_buf = FixedArray::make(kv_dim, 0.0)
  let attn_out = FixedArray::make(d_model, 0.0)
  let o_scratch = FixedArray::make(4 * cfg.head_dim, 0.0)

  let mut hash = 14695981039346656037UL
  let mut rng = 0x4751415F4B564341UL

  for pos = 0; pos < total_tokens; pos = pos + 1 {
    // Synthesize token embedding + RMSNorm
    let mut sq_sum = 0.0
    for d = 0; d < d_model; d = d + 1 {
      rng = splitmix64(rng)
      let x = ((rng & 0xFFFFFFUL).to_double() / 16777216.0) * 2.0 - 1.0
      hidden[d] = x
      sq_sum = sq_sum + x * x
    }
    let rms_inv = 1.0 / (sq_sum / d_model.to_double() + 1.0e-5).sqrt()
    for d = 0; d < d_model; d = d + 1 {
      hidden[d] = hidden[d] * rms_inv
    }

    // Layer 0 GQA
    synth_token_projections(
      hidden,
      d_model,
      q_buf,
      k_buf,
      v_buf,
      d_model,
      kv_dim,
      0x1010UL + pos.to_uint64() * 17UL,
    )
    apply_rope_heads(q_buf, cfg.num_q_heads, cfg.head_dim, pos, cos_tab, sin_tab, total_tokens)
    apply_rope_heads(k_buf, cfg.num_kv_heads, cfg.head_dim, pos, cos_tab, sin_tab, total_tokens)
    kv0.push_step(pos, k_buf, v_buf)
    gqa_broadcast_decode(q_buf, kv0, attn_out, cfg, scale, o_scratch)

    // Residual update into hidden
    for d = 0; d < d_model; d = d + 1 {
      hidden[d] = hidden[d] + 0.5 * attn_out[d]
    }

    // Layer 1 GQA
    synth_token_projections(
      hidden,
      d_model,
      q_buf,
      k_buf,
      v_buf,
      d_model,
      kv_dim,
      0x2020UL + pos.to_uint64() * 31UL,
    )
    apply_rope_heads(q_buf, cfg.num_q_heads, cfg.head_dim, pos, cos_tab, sin_tab, total_tokens)
    apply_rope_heads(k_buf, cfg.num_kv_heads, cfg.head_dim, pos, cos_tab, sin_tab, total_tokens)
    kv1.push_step(pos, k_buf, v_buf)
    gqa_broadcast_decode(q_buf, kv1, attn_out, cfg, scale, o_scratch)

    // Spot-check GQA broadcast loop against single-head reference at key steps
    if pos == 47 || pos == 127 || pos == 159 {
      for qh = 0; qh < cfg.num_q_heads; qh = qh + 5 {
        let err = verify_single_head(q_buf, kv1, attn_out, qh, cfg.group_size, scale)
        if err > 1.0e-10 {
          return 0xDEAD0001UL | pos.to_uint64()
        }
      }
    }

    // Feed decoded steps into output checksum
    if pos >= cfg.prefill_len {
      for d = 0; d < d_model; d = d + 8 {
        hash = fnv1a_u64(hash, quant_i64(attn_out[d] + hidden[d]))
      }
    }
  }

  hash
}
