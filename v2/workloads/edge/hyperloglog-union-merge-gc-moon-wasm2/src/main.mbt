// Benchmark entrypoint: Distributed HyperLogLog++ Sparse-to-Dense PoP Merger

pub fn benchmark() -> UInt64 {
  let num_pops = 16
  let pops : Array[PopHll] = Array(capacity=num_pops)
  for p = 0; p < num_pops; p = p + 1 {
    pops.push(PopHll::new(p))
  }

  // Tier 1: PoPs 0..5 are low-cardinality IoT/edge telemetry PoPs (~60..110 uniques -> stay Sparse)
  for p = 0; p < 6; p = p + 1 {
    let n_keys = 55 + p * 11
    for k = 0; k < n_keys; k = k + 1 {
      let h = hash_event(100, p % 2, k + p * 17)
      pops[p].add_hash(h)
      // Simulate duplicate requests hitting the same PoP
      if k % 3 == 0 {
        pops[p].add_hash(h)
      }
    }
  }

  // Tier 2: PoPs 6..10 are medium-cardinality PoPs (~220..500 uniques -> promote Sparse->Dense)
  for p = 6; p < 11; p = p + 1 {
    let n_keys = 210 + (p - 6) * 75
    for k = 0; k < n_keys; k = k + 1 {
      let h = hash_event(200, p - 5, k + (p - 6) * 40)
      pops[p].add_hash(h)
    }
  }

  // Tier 3: PoPs 11..15 are high-cardinality global PoPs (~1800..4200 uniques with overlap)
  for p = 11; p < num_pops; p = p + 1 {
    let n_keys = 1800 + (p - 11) * 600
    for k = 0; k < n_keys; k = k + 1 {
      let shared_k = if k % 4 == 0 { k / 4 } else { k + p * 10000 }
      let h = hash_event(300, 7, shared_k)
      pops[p].add_hash(h)
    }
  }

  let mut acc = 0xcbf29ce484222325UL
  let mut sparse_count = 0
  let mut dense_count = 0
  for p = 0; p < num_pops; p = p + 1 {
    let (est, is_sparse, active) = pops[p].estimate()
    if is_sparse == 1 {
      sparse_count = sparse_count + 1
    } else {
      dense_count = dense_count + 1
    }
    acc = mix64(acc ^ est)
    acc = mix64(acc ^ active.to_uint64())
    acc = mix64(acc ^ pops[p].digest())
  }

  // Merge low-cardinality sparse PoPs 0+1+2 into a sparse regional cluster aggregator
  let sparse_cluster = PopHll::new(100)
  sparse_cluster.merge_from(pops[0])
  sparse_cluster.merge_from(pops[1])
  let (sc_est_12, sc_sparse_12, _) = sparse_cluster.estimate()
  sparse_cluster.merge_from(pops[2])
  let (sc_est_123, sc_sparse_123, sc_active) = sparse_cluster.estimate()

  // Merge sparse + dense into regional/global aggregators
  let americas = PopHll::new(200)
  americas.merge_from(pops[3])
  americas.merge_from(pops[6])
  americas.merge_from(pops[7])
  americas.merge_from(pops[11])
  americas.merge_from(pops[12])
  let (am_est, am_sparse, am_active) = americas.estimate()

  let global = PopHll::new(999)
  global.merge_from(sparse_cluster)
  global.merge_from(americas)
  for p = 8; p < num_pops; p = p + 1 {
    if p != 11 && p != 12 {
      global.merge_from(pops[p])
    }
  }
  global.merge_from(pops[4])
  global.merge_from(pops[5])
  let (gl_est, gl_sparse, gl_active) = global.estimate()

  // Invariants: sparse PoPs remain sparse until promoted, union monotonicity holds
  if sparse_count != 6 || dense_count != 10 {
    abort("unexpected sparse/dense PoP distribution")
  }
  if sc_sparse_12 != 1 || sc_est_123 < sc_est_12 {
    abort("unexpected sparse cluster merge result")
  }
  if am_sparse != 0 || gl_sparse != 0 || gl_est < am_est || gl_est < 8000UL {
    abort("unexpected global HLL union estimate")
  }

  acc = mix64(acc ^ sc_est_12)
  acc = mix64(acc ^ sc_est_123 ^ sc_sparse_123.to_uint64() ^ sc_active.to_uint64())
  acc = mix64(acc ^ am_est ^ am_active.to_uint64())
  acc = mix64(acc ^ gl_est ^ gl_active.to_uint64())
  acc = mix64(acc ^ global.digest())
  acc = mix64(acc ^ sparse_cluster.digest())
  acc
}
