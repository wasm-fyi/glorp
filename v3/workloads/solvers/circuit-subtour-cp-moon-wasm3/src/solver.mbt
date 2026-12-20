pub struct SolveOutcome {
  ok : Bool
  best_cost : Int
  tour : Array[Int]
  stats : CircuitStats
}

fn bnb_search(
  inst : CircuitInstance,
  state : CircuitState,
  ws : SccWorkspace,
  stats : CircuitStats,
  best_cost : Ref[Int],
  best_tour : Array[Int],
  node_limit : Int,
) -> Unit {
  if stats.nodes >= node_limit {
    return
  }
  stats.nodes = stats.nodes + 1

  if !propagate_circuit(state, ws, stats) {
    stats.backtracks = stats.backtracks + 1
    return
  }

  let lb = circuit_cost_lb(inst, state)
  if lb >= best_cost.val {
    stats.lb_prunes = stats.lb_prunes + 1
    stats.backtracks = stats.backtracks + 1
    return
  }

  // Pick unfixed variable with smallest domain (MRV); tie-break by smallest outgoing min cost
  let n = inst.n
  let mut best_u = -1
  let mut best_sz = 1000000
  for u = 0; u < n; u = u + 1 {
    let sz = state.doms[u].size
    if sz > 1 && sz < best_sz {
      best_sz = sz
      best_u = u
    }
  }

  if best_u == -1 {
    // All fixed -> verify Hamiltonian cycle and compute exact cost
    let mut total = 0
    for u = 0; u < n; u = u + 1 {
      let v = state.doms[u].first()
      total = total + inst.costs[u * n + v]
    }
    if total < best_cost.val {
      best_cost.val = total
      for u = 0; u < n; u = u + 1 {
        best_tour[u] = state.doms[u].first()
      }
    }
    return
  }

  // Collect and sort candidate successors by cost ascending
  let cands : Array[Int] = []
  let mut bits = state.doms[best_u].bits
  while bits != 0UL {
    let v = bits.ctz()
    bits = bits & (bits - 1UL)
    cands.push(v)
  }
  let base = best_u * n
  for i = 1; i < cands.length(); i = i + 1 {
    let key = cands[i]
    let kc = inst.costs[base + key]
    let mut j = i - 1
    while j >= 0 && inst.costs[base + cands[j]] > kc {
      cands[j + 1] = cands[j]
      j = j - 1
    }
    cands[j + 1] = key
  }

  let snap = state.snapshot()
  for ci = 0; ci < cands.length(); ci = ci + 1 {
    let v = cands[ci]
    state.restore(snap)
    let (ok, _) = fix_arc(state, best_u, v, stats)
    if ok {
      bnb_search(inst, state, ws, stats, best_cost, best_tour, node_limit)
    } else {
      stats.backtracks = stats.backtracks + 1
    }
    if stats.nodes >= node_limit {
      break
    }
  }
  state.restore(snap)
}

pub fn solve_circuit(inst : CircuitInstance) -> SolveOutcome {
  let state = CircuitState::from_instance(inst)
  let ws = SccWorkspace::new(inst.n)
  let stats = CircuitStats::new()
  let best_cost : Ref[Int] = { val: 1000000000 }
  let best_tour = Array::make(inst.n, -1)
  bnb_search(inst, state, ws, stats, best_cost, best_tour, 40000)
  {
    ok: best_tour[0] != -1,
    best_cost: best_cost.val,
    tour: best_tour,
    stats,
  }
}

pub fn verify_hamiltonian_tour(inst : CircuitInstance, tour : Array[Int], cost : Int) -> Bool {
  let n = inst.n
  if tour.length() != n {
    return false
  }
  let mut cur = 0
  let mut visited = 0UL
  let mut sum = 0
  for step = 0; step < n; step = step + 1 {
    let bit = 1UL << cur
    if (visited & bit) != 0UL {
      return false
    }
    visited = visited | bit
    let nxt = tour[cur]
    if nxt < 0 || nxt >= n || !inst.init_doms[cur].contains(nxt) {
      return false
    }
    sum = sum + inst.costs[cur * n + nxt]
    cur = nxt
  }
  cur == 0 && visited == (if n == 64 { 0xFFFF_FFFF_FFFF_FFFFUL } else { (1UL << n) - 1UL }) && sum == cost
}

fn splitmix64(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9e3779b97f4a7c15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

/// Build clustered asymmetric routing instance with guaranteed planted Hamiltonian tour + decoy short cycles
pub fn build_clustered_circuit(
  id : Int,
  n : Int,
  k_out : Int,
  seed : UInt64,
) -> CircuitInstance {
  let rng : Ref[UInt64] = { val: seed }
  let xs = Array::makei(n, fn(i) {
    let cluster = i / 4
    let cx = (cluster % 3) * 40 + 10
    let cy = (cluster / 3) * 40 + 10
    cx + (splitmix64(rng) % 16UL).to_int() + 0 * cy
  })
  let ys = Array::makei(n, fn(i) {
    let cluster = i / 4
    let cy = (cluster / 3) * 40 + 10
    cy + (splitmix64(rng) % 16UL).to_int()
  })

  let costs = Array::make(n * n, 0)
  for u = 0; u < n; u = u + 1 {
    for v = 0; v < n; v = v + 1 {
      let dx = xs[u] - xs[v]
      let dy = ys[u] - ys[v]
      let dist2 = dx * dx + dy * dy
      let asym = ((u * 7 + v * 13) % 11) + 1
      costs[u * n + v] = dist2 / 8 + asym + 5
    }
  }

  // Plant a shuffled Hamiltonian backbone cycle so feasibility is guaranteed
  let perm = Array::makei(n, fn(i) { i })
  for i = n - 1; i > 0; i = i - 1 {
    let j = (splitmix64(rng) % (i + 1).to_uint64()).to_int()
    let tmp = perm[i]
    perm[i] = perm[j]
    perm[j] = tmp
  }

  let init_doms = Array::makei(n, fn(_) { Dom64::new(0UL) })
  for i = 0; i < n; i = i + 1 {
    let u = perm[i]
    let v = perm[(i + 1) % n]
    init_doms[u].bits = init_doms[u].bits | (1UL << v)
  }

  // Also add k_out nearest-cost neighbors per node (creates tempting intra-cluster subtours!)
  for u = 0; u < n; u = u + 1 {
    let order = Array::makei(n, fn(v) { v })
    for i = 1; i < n; i = i + 1 {
      let key = order[i]
      let kc = costs[u * n + key]
      let mut j = i - 1
      while j >= 0 && costs[u * n + order[j]] > kc {
        order[j + 1] = order[j]
        j = j - 1
      }
      order[j + 1] = key
    }
    let mut added = 0
    for idx = 0; idx < n && added < k_out; idx = idx + 1 {
      let v = order[idx]
      if v != u {
        init_doms[u].bits = init_doms[u].bits | (1UL << v)
        added = added + 1
      }
    }
    init_doms[u].size = init_doms[u].bits.popcnt()
  }

  { id, n, init_doms, costs }
}

/// Build directed modular grid tour (e.g. 4x4 or 4x5 rook+knight-like candidate arcs)
pub fn build_grid_circuit(id : Int, rows : Int, cols : Int, seed : UInt64) -> CircuitInstance {
  let n = rows * cols
  let rng : Ref[UInt64] = { val: seed }
  let costs = Array::make(n * n, 500)
  let init_doms = Array::makei(n, fn(_) { Dom64::new(0UL) })

  // Snake Hamiltonian tour guaranteed on even-row or even-col grids
  let snake : Array[Int] = []
  for r = 0; r < rows; r = r + 1 {
    if r % 2 == 0 {
      for c = 0; c < cols; c = c + 1 {
        snake.push(r * cols + c)
      }
    } else {
      for c = cols - 1; c >= 0; c = c - 1 {
        snake.push(r * cols + c)
      }
    }
  }
  for i = 0; i < n; i = i + 1 {
    let u = snake[i]
    let v = snake[(i + 1) % n]
    init_doms[u].bits = init_doms[u].bits | (1UL << v)
    costs[u * n + v] = 10 + (splitmix64(rng) % 20UL).to_int()
  }

  // Add 4-neighbor + diagonal/knight moves with varying costs
  let drs = [-1, 1, 0, 0, -1, 1, -2, 2]
  let dcs = [0, 0, -1, 1, 1, -1, 1, -1]
  for r = 0; r < rows; r = r + 1 {
    for c = 0; c < cols; c = c + 1 {
      let u = r * cols + c
      for d = 0; d < 8; d = d + 1 {
        let nr = r + drs[d]
        let nc = c + dcs[d]
        if nr >= 0 && nr < rows && nc >= 0 && nc < cols {
          let v = nr * cols + nc
          if u != v {
            init_doms[u].bits = init_doms[u].bits | (1UL << v)
            if costs[u * n + v] >= 500 {
              costs[u * n + v] = 6 + (splitmix64(rng) % 25UL).to_int()
            }
          }
        }
      }
      init_doms[u].size = init_doms[u].bits.popcnt()
    }
  }

  { id, n, init_doms, costs }
}
