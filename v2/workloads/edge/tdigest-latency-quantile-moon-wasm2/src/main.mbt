// Benchmark Entrypoint: Merging t-digest Streaming Tail-Latency Quantile Estimator

fn splitmix64(state : Ref[UInt64]) -> UInt64 {
  let mut z = state.val + 0x9e3779b97f4a7c15UL
  state.val = z
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn rand_unit(state : Ref[UInt64]) -> Double {
  let r = splitmix64(state) >> 11
  r.reinterpret_as_int64().to_double() / 9007199254740992.0
}

// Synthesize realistic multi-modal + Pareto heavy-tail edge worker latency (milliseconds)
fn sample_edge_latency_ms(state : Ref[UInt64], pop_id : Int) -> Double {
  let u1 = rand_unit(state)
  let u2 = rand_unit(state)
  let pop_bias = pop_id.to_double() * 0.18
  if u1 < 0.72 {
    // Edge L1 cache hit: tight 0.8ms .. 4.5ms
    0.8 + pop_bias * 0.2 + u2 * 3.7
  } else if u1 < 0.95 {
    // Regional origin fetch: 14ms .. 62ms
    14.0 + pop_bias + u2 * 48.0
  } else if u1 < 0.992 {
    // Cold isolate boot + TLS handshake: 85ms .. 240ms
    85.0 + pop_bias * 2.0 + u2 * 155.0
  } else {
    // Extreme Pareto heavy tail: bounded reciprocal (1 - u)^(-0.7)
    let denom = 1.0 - u2 * 0.98
    220.0 / (denom * denom)
  }
}

fn build_merge_tree(digests : Array[TDigest], lo : Int, hi : Int) -> MergeTree {
  if lo + 1 >= hi {
    Leaf(digests[lo])
  } else {
    let mid = (lo + hi) / 2
    Node(build_merge_tree(digests, lo, mid), build_merge_tree(digests, mid, hi))
  }
}

fn hash_u64(acc : UInt64, v : UInt64) -> UInt64 {
  (acc ^ v) * 1099511628211UL
}

pub fn benchmark() -> UInt64 {
  let rng : Ref[UInt64] = { val: 0x243f6a8885a308d3UL }
  let num_pops = 16
  let samples_per_pop = 500
  let compression = 120.0

  let pop_digests : Array[TDigest] = []
  let mut p = 0
  while p < num_pops {
    let td = TDigest::new(compression)
    let mut s = 0
    while s < samples_per_pop {
      let lat = sample_edge_latency_ms(rng, p)
      let weight = if (s % 17) == 0 { 2.0 } else { 1.0 }
      td.add(lat, weight)
      s = s + 1
    }
    pop_digests.push(td)
    p = p + 1
  }

  // Merge all PoP t-digests via WasmGC binary merge tree
  let tree = build_merge_tree(pop_digests, 0, pop_digests.length())
  let global_td = merge_tree_eval(tree)

  // Multivalue quantile summary
  let (p50, p95, p99, p999) = global_td.tail_summary()
  let p90 = global_td.quantile(0.90)
  let p9995 = global_td.quantile(0.9995)
  let cdf20 = global_td.cdf(20.0)
  let cdf200 = global_td.cdf(200.0)

  // Quantize to microseconds via nontrapping fptoint for exact deterministic digest
  let mut h : UInt64 = 14695981039346656037UL
  h = hash_u64(h, (p50 * 1000.0).to_int64().reinterpret_as_uint64())
  h = hash_u64(h, (p90 * 1000.0).to_int64().reinterpret_as_uint64())
  h = hash_u64(h, (p95 * 1000.0).to_int64().reinterpret_as_uint64())
  h = hash_u64(h, (p99 * 1000.0).to_int64().reinterpret_as_uint64())
  h = hash_u64(h, (p999 * 1000.0).to_int64().reinterpret_as_uint64())
  h = hash_u64(h, (p9995 * 1000.0).to_int64().reinterpret_as_uint64())
  h = hash_u64(h, (cdf20 * 1000000.0).to_int64().reinterpret_as_uint64())
  h = hash_u64(h, (cdf200 * 1000000.0).to_int64().reinterpret_as_uint64())
  h = hash_u64(h, global_td.centroids.length().to_uint64())

  // Also include per-PoP p99 checks
  p = 0
  while p < pop_digests.length() {
    let pop_p99 = pop_digests[p].quantile(0.99)
    h = hash_u64(h, (pop_p99 * 1000.0).to_int64().reinterpret_as_uint64())
    p = p + 1
  }

  // Monotonicity invariant check
  if !(p50 <= p90 && p90 <= p95 && p95 <= p99 && p99 <= p999 && p999 <= p9995) {
    return 0UL
  }
  h
}
