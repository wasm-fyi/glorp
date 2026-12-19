fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn quant_f64(v : Double, scale : Double) -> UInt64 {
  let s = v * scale
  let q = if s >= 0.0 { (s + 0.5).to_int64() } else { (s - 0.5).to_int64() }
  q.reinterpret_as_uint64()
}

pub fn benchmark() -> UInt64 {
  let rng : Ref[UInt64] = { val: 0x9E3779B97F4A7C15UL }

  // 1. Kuhn Poker External-Sampling MCCFR (20,000 iterations)
  let kuhn_infosets : @hashmap.HashMap[String, InfoSet] = @hashmap.HashMap::new(capacity=32)
  let kuhn_iters = 10000
  for t = 1; t <= kuhn_iters; t = t + 1 {
    // Sample distinct pair of cards from {0, 1, 2}
    let c0 = (next_u64(rng) % 3UL).to_int()
    let c1 = (c0 + 1 + (next_u64(rng) % 2UL).to_int()) % 3
    let w = t.to_double()
    let _ = kuhn_mccfr(kuhn_infosets, c0, c1, "", t % 2, rng, w)
  }

  let (kuhn_ev, kuhn_expl) = kuhn_exploitability(kuhn_infosets)
  // Exact Nash game value is -1/18 = -0.055556; exploitability should converge < 0.03
  if kuhn_infosets.length() != 12 {
    return 0xDEAD0001UL
  }
  if kuhn_expl > 0.03 || kuhn_ev < -0.10 || kuhn_ev > -0.01 {
    return 0xDEAD0002UL
  }

  // Verify P0 K strategy bets more often than Q or J at root
  let p0_j = match kuhn_infosets.get("K:J:") {
    Some(info) => average_strategy(info)
    None => return 0xDEAD0003UL
  }
  let p0_k = match kuhn_infosets.get("K:K:") {
    Some(info) => average_strategy(info)
    None => return 0xDEAD0004UL
  }
  // In Kuhn Nash, P0(K) bets 3*alpha whereas P0(J) bets alpha
  if p0_k[1] <= p0_j[1] {
    return 0xDEAD0005UL
  }

  // 2. Leduc Hold'em External-Sampling MCCFR (3,000 iterations)
  let leduc_infosets : @hashmap.HashMap[String, InfoSet] = @hashmap.HashMap::new(capacity=512)
  let leduc_iters = 3000
  for t = 1; t <= leduc_iters; t = t + 1 {
    let (c0, c1, board) = sample_leduc_deal(rng)
    let w = t.to_double()
    let _ = leduc_mccfr(leduc_infosets, c0, c1, board, "", t % 2, rng, w)
  }
  if leduc_infosets.length() < 200 {
    return 0xDEAD0006UL
  }
  let leduc_ev = leduc_expected_ev(leduc_infosets)

  let mut h = 14695981039346656037UL
  h = fnv1a_u64(h, kuhn_infosets.length().to_uint64())
  h = fnv1a_u64(h, quant_f64(kuhn_ev, 100000.0))
  h = fnv1a_u64(h, quant_f64(kuhn_expl, 100000.0))
  h = fnv1a_u64(h, quant_f64(p0_j[1], 10000.0))
  h = fnv1a_u64(h, quant_f64(p0_k[1], 10000.0))
  h = fnv1a_u64(h, leduc_infosets.length().to_uint64())
  h = fnv1a_u64(h, quant_f64(leduc_ev, 10000.0))

  // Mix canonical Kuhn infoset strategies in deterministic key order
  let kuhn_keys = [
    "K:J:", "K:Q:", "K:K:",
    "K:J:p", "K:Q:p", "K:K:p",
    "K:J:b", "K:Q:b", "K:K:b",
    "K:J:pb", "K:Q:pb", "K:K:pb",
  ]
  for i = 0; i < kuhn_keys.length(); i = i + 1 {
    match kuhn_infosets.get(kuhn_keys[i]) {
      Some(info) => {
        let avg = average_strategy(info)
        h = fnv1a_u64(h, quant_f64(avg[0], 10000.0))
        h = fnv1a_u64(h, quant_f64(avg[1], 10000.0))
        h = fnv1a_u64(h, info.visits.to_uint64())
      }
      None => ()
    }
  }

  // Mix key Leduc preflop & flop infosets
  let leduc_probe_keys = [
    "L:J:_:", "L:Q:_:", "L:K:_:",
    "L:J:_:r", "L:Q:_:r", "L:K:_:r",
    "L:K:K:cc/", "L:Q:Q:cc/", "L:J:K:rr/",
  ]
  for i = 0; i < leduc_probe_keys.length(); i = i + 1 {
    match leduc_infosets.get(leduc_probe_keys[i]) {
      Some(info) => {
        let avg = average_strategy(info)
        for a = 0; a < info.num_actions; a = a + 1 {
          h = fnv1a_u64(h, quant_f64(avg[a], 10000.0))
        }
        h = fnv1a_u64(h, info.visits.to_uint64())
      }
      None => ()
    }
  }

  h
}
