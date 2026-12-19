///|
fn splitmix64(state : UInt64) -> (UInt64, UInt64) {
  let next = state + 0x9E3779B97F4A7C15UL
  let mut z = next
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  (z ^ (z >> 31), next)
}

///|
fn fnv1a64_bytes(h_init : UInt64, bytes : Bytes) -> UInt64 {
  let mut h = h_init
  for i = 0; i < bytes.length(); i = i + 1 {
    h = (h ^ bytes[i].to_uint64()) * 1099511628211UL
  }
  h
}

///|
fn fnv1a64_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
/// Simulate 6 replicated edge PoP shopping carts across partitions, delta gossip,
/// concurrent add-wins-over-remove conflicts, and algebraic lattice verification.
pub fn run_cart_simulation() -> UInt64 {
  let mut rng = 0x435244545F4F5253UL
  let mut h = 14695981039346656037UL
  let num_replicas = 6
  let num_sessions = 48

  let mut law_failures = 0
  let mut total_adds = 0
  let mut total_removes = 0
  let mut total_joins = 0

  for sess = 0; sess < num_sessions; sess = sess + 1 {
    let replicas : Array[CausalORSet] = []
    for _r = 0; _r < num_replicas; _r = _r + 1 {
      replicas.push(CausalORSet::new())
    }
    let delta_queues : Array[Array[CausalORSet]] = []
    for _r = 0; _r < num_replicas; _r = _r + 1 {
      delta_queues.push([])
    }

    // Phase A: Initial concurrent browsing before partition
    for step = 0; step < 36; step = step + 1 {
      let (r0, s1) = splitmix64(rng)
      rng = s1
      let rep = (r0 % num_replicas.to_uint64()).to_int()
      let sku = 100 + ((r0 >> 8) % 24UL).to_int()
      let unit_tag = ((r0 >> 16) % 3UL).to_int()
      let item_id = (sku << 4) | unit_tag

      if ((r0 >> 20) & 3UL) == 0UL {
        let d = replicas[rep].remove(item_id)
        total_removes = total_removes + 1
        let peer = (rep + 1) % num_replicas
        delta_queues[peer].push(d)
      } else {
        let d = replicas[rep].add(rep, item_id)
        total_adds = total_adds + 1
        let peer = (rep + 1) % num_replicas
        delta_queues[peer].push(d)
      }
    }

    // Deliver queued deltas for pre-partition convergence
    for rep = 0; rep < num_replicas; rep = rep + 1 {
      let q = delta_queues[rep]
      for k = 0; k < q.length(); k = k + 1 {
        replicas[rep] = CausalORSet::join(replicas[rep], q[k])
        total_joins = total_joins + 1
      }
      delta_queues[rep] = []
    }

    // Phase B: Network split! Group A {0,1,2} vs Group B {3,4,5}
    for step = 0; step < 48; step = step + 1 {
      let (r0, s1) = splitmix64(rng)
      rng = s1
      let rep = (r0 % num_replicas.to_uint64()).to_int()
      let sku = 100 + ((r0 >> 8) % 24UL).to_int()
      let unit_tag = ((r0 >> 16) % 3UL).to_int()
      let item_id = (sku << 4) | unit_tag

      if ((r0 >> 22) & 3UL) == 0UL {
        let _ = replicas[rep].remove(item_id)
        total_removes = total_removes + 1
      } else {
        let _ = replicas[rep].add(rep, item_id)
        total_adds = total_adds + 1
      }

      // Intra-partition gossip only
      if (step & 3) == 3 {
        let partner = if rep < 3 { (rep + 1) % 3 } else { 3 + ((rep - 3 + 1) % 3) }
        let m = CausalORSet::join(replicas[rep], replicas[partner])
        replicas[rep] = m
        replicas[partner] = m.clone()
        total_joins = total_joins + 1
      }
    }

    // Verify CRDT lattice laws on partitioned replicas {0, 2, 4}
    if sess % 8 == 0 {
      let ab = CausalORSet::join(replicas[0], replicas[2])
      let ba = CausalORSet::join(replicas[2], replicas[0])
      if not(ab.equals(ba)) {
        law_failures = law_failures + 1
      }
      let ab_c = CausalORSet::join(ab, replicas[4])
      let bc = CausalORSet::join(replicas[2], replicas[4])
      let a_bc = CausalORSet::join(replicas[0], bc)
      if not(ab_c.equals(a_bc)) {
        law_failures = law_failures + 1
      }
      let aa = CausalORSet::join(replicas[0], replicas[0])
      if not(aa.equals(replicas[0])) {
        law_failures = law_failures + 1
      }
    }

    // Phase C: Partition heals - full anti-entropy ring convergence (2 rounds)
    for _round = 0; _round < 2; _round = _round + 1 {
      for rep = 0; rep < num_replicas; rep = rep + 1 {
        let next = (rep + 1) % num_replicas
        let merged = CausalORSet::join(replicas[rep], replicas[next])
        replicas[rep] = merged
        replicas[next] = merged.clone()
        total_joins = total_joins + 1
      }
    }
    for rep = 0; rep < num_replicas; rep = rep + 1 {
      let merged = CausalORSet::join(replicas[0], replicas[rep])
      replicas[0] = merged
      replicas[rep] = merged.clone()
      total_joins = total_joins + 1
    }

    // Verify global convergence across all 6 replicas
    for rep = 1; rep < num_replicas; rep = rep + 1 {
      if not(replicas[0].equals(replicas[rep])) {
        law_failures = law_failures + 100
      }
    }

    let buf = @buffer.new(size_hint=256)
    replicas[0].encode(buf)
    h = fnv1a64_bytes(h, buf.to_bytes())
    h = fnv1a64_u64(h, replicas[0].size().to_uint64())
  }

  if law_failures != 0 {
    return 0xDEAD0000UL | law_failures.to_uint64()
  }
  h = fnv1a64_u64(h, total_adds.to_uint64())
  h = fnv1a64_u64(h, total_removes.to_uint64())
  h = fnv1a64_u64(h, total_joins.to_uint64())
  h
}
