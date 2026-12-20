#derive(Eq)
pub struct HeapItem {
  dist : Int
  node : Int
}

///| PairingHeap in moonbitlang/core/priority_queue is a max-heap,
///| so smaller `dist` compares greater to act as a min-heap.
pub impl Compare for HeapItem with compare(self, other) -> Int {
  if self.dist != other.dist {
    other.dist.compare(self.dist)
  } else {
    other.node.compare(self.node)
  }
}

#derive(Eq)
pub struct ImportanceItem {
  score : Int
  node : Int
}

pub impl Compare for ImportanceItem with compare(self, other) -> Int {
  if self.score != other.score {
    other.score.compare(self.score)
  } else {
    other.node.compare(self.node)
  }
}

const INF : Int = 0x3FFFFFFF

pub struct ContractionHierarchy {
  n : Int
  rank : Array[Int]
  up_fwd : Array[Array[Edge]]
  up_rev : Array[Array[Edge]] // downward edges (to lower-rank nodes) for stall-on-demand
  down_rev : Array[Array[Edge]] // reversed upward edges from dst toward higher ranks
  down_fwd : Array[Array[Edge]] // forward downward edges for backward stall-on-demand
  shortcut_count : Int
}

priv struct WorkAdj {
  fwd : Array[Array[Edge]]
  rev : Array[Array[Edge]]
}

fn WorkAdj::new(g : RoadGraph) -> WorkAdj {
  let fwd : Array[Array[Edge]] = Array::makei(g.n, fn(i) { g.fwd[i].copy() })
  let rev : Array[Array[Edge]] = Array::makei(g.n, fn(i) { g.rev[i].copy() })
  { fwd, rev }
}

fn upsert_edge(list : Array[Edge], to : Int, w : Int, mid : Int) -> Unit {
  for i = 0; i < list.length(); i = i + 1 {
    if list[i].to == to {
      if w < list[i].w {
        list[i] = { to, w, mid }
      }
      return
    }
  }
  list.push({ to, w, mid })
}

priv struct WitnessState {
  dist : Array[Int]
  hops : Array[Int]
  stamp : Array[Int]
  mut cur_stamp : Int
}

fn WitnessState::new(n : Int) -> WitnessState {
  {
    dist: Array::make(n, INF),
    hops: Array::make(n, 0),
    stamp: Array::make(n, 0),
    cur_stamp: 0,
  }
}

fn witness_search(
  adj : WorkAdj,
  ws : WitnessState,
  contracted : Array[Bool],
  src : Int,
  avoid : Int,
  max_dist : Int,
  max_hops : Int,
  max_settled : Int,
) -> Int {
  ws.cur_stamp = ws.cur_stamp + 1
  let st = ws.cur_stamp
  ws.stamp[src] = st
  ws.dist[src] = 0
  ws.hops[src] = 0

  let pq : @priority_queue.PriorityQueue[HeapItem] = @priority_queue.PriorityQueue([])
  pq.push({ dist: 0, node: src })
  let mut settled = 0

  while !pq.is_empty() {
    let cur = pq.pop().unwrap()
    let u = cur.node
    if cur.dist != ws.dist[u] {
      continue
    }
    if cur.dist > max_dist {
      break
    }
    settled = settled + 1
    if settled > max_settled {
      break
    }
    let hu = ws.hops[u]
    if hu >= max_hops {
      continue
    }
    let edges = adj.fwd[u]
    for i = 0; i < edges.length(); i = i + 1 {
      let e = edges[i]
      let nxt = e.to
      if nxt == avoid || contracted[nxt] {
        continue
      }
      let nd = cur.dist + e.w
      if nd > max_dist {
        continue
      }
      let prev_d = if ws.stamp[nxt] == st { ws.dist[nxt] } else { INF }
      if nd < prev_d {
        ws.stamp[nxt] = st
        ws.dist[nxt] = nd
        ws.hops[nxt] = hu + 1
        pq.push({ dist: nd, node: nxt })
      }
    }
  }
  st
}

priv struct ShortcutSpec {
  u : Int
  v : Int
  w : Int
  mid : Int
}

fn evaluate_contraction(
  adj : WorkAdj,
  ws : WitnessState,
  contracted : Array[Bool],
  level : Array[Int],
  c_nbrs : Array[Int],
  v : Int,
  commit : Bool,
) -> (Int, Array[ShortcutSpec]) {
  let in_edges = adj.rev[v]
  let out_edges = adj.fwd[v]

  let active_in : Array[Edge] = []
  for i = 0; i < in_edges.length(); i = i + 1 {
    if !contracted[in_edges[i].to] {
      active_in.push(in_edges[i])
    }
  }
  let active_out : Array[Edge] = []
  for i = 0; i < out_edges.length(); i = i + 1 {
    if !contracted[out_edges[i].to] {
      active_out.push(out_edges[i])
    }
  }

  let mut max_out_w = 0
  for i = 0; i < active_out.length(); i = i + 1 {
    if active_out[i].w > max_out_w {
      max_out_w = active_out[i].w
    }
  }

  let shortcuts : Array[ShortcutSpec] = []
  let mut sc_count = 0

  for i = 0; i < active_in.length(); i = i + 1 {
    let u = active_in[i].to
    let wu = active_in[i].w
    let limit = wu + max_out_w
    let st = witness_search(adj, ws, contracted, u, v, limit, 5, 64)
    for j = 0; j < active_out.length(); j = j + 1 {
      let wnode = active_out[j].to
      if u == wnode {
        continue
      }
      let cand = wu + active_out[j].w
      let wit = if ws.stamp[wnode] == st { ws.dist[wnode] } else { INF }
      if cand < wit {
        sc_count = sc_count + 1
        if commit {
          shortcuts.push({ u, v: wnode, w: cand, mid: v })
        }
      }
    }
  }

  let edge_diff = sc_count - (active_in.length() + active_out.length())
  let importance = edge_diff * 4 + c_nbrs[v] * 2 + level[v]
  (importance, shortcuts)
}

pub fn preprocess_ch(g : RoadGraph) -> ContractionHierarchy {
  let n = g.n
  let adj = WorkAdj::new(g)
  let ws = WitnessState::new(n)
  let contracted = Array::make(n, false)
  let level = Array::make(n, 0)
  let c_nbrs = Array::make(n, 0)
  let rank = Array::make(n, 0)

  let pq : @priority_queue.PriorityQueue[ImportanceItem] = @priority_queue.PriorityQueue([])
  for v = 0; v < n; v = v + 1 {
    let (imp, _) = evaluate_contraction(adj, ws, contracted, level, c_nbrs, v, false)
    pq.push({ score: imp, node: v })
  }

  let mut cur_rank = 0
  let mut total_shortcuts = 0

  while !pq.is_empty() {
    let item = pq.pop().unwrap()
    let v = item.node
    if contracted[v] {
      continue
    }
    let (fresh_imp, _) = evaluate_contraction(adj, ws, contracted, level, c_nbrs, v, false)
    // Lazy update check against next item in queue
    let mut should_defer = false
    match pq.peek() {
      Some(nxt) => {
        if fresh_imp > nxt.score {
          should_defer = true
        }
      }
      None => ()
    }
    if should_defer {
      pq.push({ score: fresh_imp, node: v })
      continue
    }

    let (_, shortcuts) = evaluate_contraction(adj, ws, contracted, level, c_nbrs, v, true)
    contracted[v] = true
    rank[v] = cur_rank
    cur_rank = cur_rank + 1

    for i = 0; i < shortcuts.length(); i = i + 1 {
      let sc = shortcuts[i]
      upsert_edge(adj.fwd[sc.u], sc.v, sc.w, sc.mid)
      upsert_edge(adj.rev[sc.v], sc.u, sc.w, sc.mid)
      total_shortcuts = total_shortcuts + 1
    }

    let new_lvl = level[v] + 1
    for i = 0; i < adj.rev[v].length(); i = i + 1 {
      let u = adj.rev[v][i].to
      if !contracted[u] {
        c_nbrs[u] = c_nbrs[u] + 1
        if new_lvl > level[u] {
          level[u] = new_lvl
        }
      }
    }
    for i = 0; i < adj.fwd[v].length(); i = i + 1 {
      let wnode = adj.fwd[v][i].to
      if !contracted[wnode] {
        c_nbrs[wnode] = c_nbrs[wnode] + 1
        if new_lvl > level[wnode] {
          level[wnode] = new_lvl
        }
      }
    }
  }

  let up_fwd : Array[Array[Edge]] = Array::makei(n, fn(_i) { [] })
  let up_rev : Array[Array[Edge]] = Array::makei(n, fn(_i) { [] })
  let down_rev : Array[Array[Edge]] = Array::makei(n, fn(_i) { [] })
  let down_fwd : Array[Array[Edge]] = Array::makei(n, fn(_i) { [] })

  for u = 0; u < n; u = u + 1 {
    for i = 0; i < adj.fwd[u].length(); i = i + 1 {
      let e = adj.fwd[u][i]
      let v = e.to
      if rank[u] < rank[v] {
        up_fwd[u].push(e)
        up_rev[v].push({ to: u, w: e.w, mid: e.mid })
      } else {
        down_rev[v].push({ to: u, w: e.w, mid: e.mid })
        down_fwd[u].push(e)
      }
    }
  }

  {
    n,
    rank,
    up_fwd,
    up_rev,
    down_rev,
    down_fwd,
    shortcut_count: total_shortcuts,
  }
}

pub struct ChQueryResult {
  dist : Int
  settled_fwd : Int
  settled_bwd : Int
  path_len : Int
  path_hash : UInt64
}

fn unpack_edge(
  ch : ContractionHierarchy,
  u : Int,
  v : Int,
  mid : Int,
  out_nodes : Array[Int],
  depth : Int,
) -> Unit {
  if mid < 0 || depth > 32 {
    out_nodes.push(v)
    return
  }
  // Find (u -> mid) in up_fwd[u] or down_fwd[u]
  let mut m1 = -1
  let list_u = if ch.rank[u] < ch.rank[mid] {
    ch.up_fwd[u]
  } else {
    ch.down_fwd[u]
  }
  for i = 0; i < list_u.length(); i = i + 1 {
    if list_u[i].to == mid {
      m1 = list_u[i].mid
      break
    }
  }
  unpack_edge(ch, u, mid, m1, out_nodes, depth + 1)

  // Find (mid -> v) in up_fwd[mid] or down_fwd[mid]
  let mut m2 = -1
  let list_m = if ch.rank[mid] < ch.rank[v] {
    ch.up_fwd[mid]
  } else {
    ch.down_fwd[mid]
  }
  for i = 0; i < list_m.length(); i = i + 1 {
    if list_m[i].to == v {
      m2 = list_m[i].mid
      break
    }
  }
  unpack_edge(ch, mid, v, m2, out_nodes, depth + 1)
}

pub fn query_ch(ch : ContractionHierarchy, src : Int, dst : Int) -> ChQueryResult {
  if src == dst {
    return {
      dist: 0,
      settled_fwd: 1,
      settled_bwd: 1,
      path_len: 1,
      path_hash: fnv1a_u64(14695981039346656037UL, src.to_uint64()),
    }
  }
  let n = ch.n
  let dist_f = Array::make(n, INF)
  let dist_b = Array::make(n, INF)
  let par_f = Array::make(n, -1)
  let mid_f = Array::make(n, -1)
  let par_b = Array::make(n, -1)
  let mid_b = Array::make(n, -1)

  let pq_f : @priority_queue.PriorityQueue[HeapItem] = @priority_queue.PriorityQueue([])
  let pq_b : @priority_queue.PriorityQueue[HeapItem] = @priority_queue.PriorityQueue([])

  dist_f[src] = 0
  dist_b[dst] = 0
  pq_f.push({ dist: 0, node: src })
  pq_b.push({ dist: 0, node: dst })

  let mut best = INF
  let mut meet = -1
  let mut settled_f = 0
  let mut settled_b = 0

  while !pq_f.is_empty() || !pq_b.is_empty() {
    let top_f = match pq_f.peek() {
      Some(it) => it.dist
      None => INF
    }
    let top_b = match pq_b.peek() {
      Some(it) => it.dist
      None => INF
    }
    if top_f >= best && top_b >= best {
      break
    }

    if top_f <= top_b && !pq_f.is_empty() {
      let cur = pq_f.pop().unwrap()
      let u = cur.node
      if cur.dist != dist_f[u] {
        continue
      }
      if cur.dist >= best {
        continue
      }

      // Stall-on-demand in forward search via incoming downward edges p -> u (rank[p] > rank[u])
      let mut stalled = false
      let down_in = ch.down_rev[u]
      for i = 0; i < down_in.length(); i = i + 1 {
        let p = down_in[i].to
        if dist_f[p] < INF && dist_f[p] + down_in[i].w < cur.dist {
          stalled = true
          break
        }
      }
      if stalled {
        continue
      }

      settled_f = settled_f + 1
      if dist_b[u] < INF && cur.dist + dist_b[u] < best {
        best = cur.dist + dist_b[u]
        meet = u
      }

      let edges = ch.up_fwd[u]
      for i = 0; i < edges.length(); i = i + 1 {
        let e = edges[i]
        let nd = cur.dist + e.w
        if nd < dist_f[e.to] {
          dist_f[e.to] = nd
          par_f[e.to] = u
          mid_f[e.to] = e.mid
          pq_f.push({ dist: nd, node: e.to })
        }
      }
    } else if !pq_b.is_empty() {
      let cur = pq_b.pop().unwrap()
      let u = cur.node
      if cur.dist != dist_b[u] {
        continue
      }
      if cur.dist >= best {
        continue
      }

      // Stall-on-demand in backward search via outgoing upward edges u -> p (rank[u] < rank[p])
      let mut stalled = false
      let up_out = ch.up_fwd[u]
      for i = 0; i < up_out.length(); i = i + 1 {
        let p = up_out[i].to
        if dist_b[p] < INF && dist_b[p] + up_out[i].w < cur.dist {
          stalled = true
          break
        }
      }
      if stalled {
        continue
      }

      settled_b = settled_b + 1
      if dist_f[u] < INF && dist_f[u] + cur.dist < best {
        best = dist_f[u] + cur.dist
        meet = u
      }

      let edges = ch.down_rev[u]
      for i = 0; i < edges.length(); i = i + 1 {
        let e = edges[i]
        let nd = cur.dist + e.w
        if nd < dist_b[e.to] {
          dist_b[e.to] = nd
          par_b[e.to] = u
          mid_b[e.to] = e.mid
          pq_b.push({ dist: nd, node: e.to })
        }
      }
    }
  }

  let unpacked : Array[Int] = []
  if meet >= 0 && best < INF {
    // Reconstruct forward chain src -> ... -> meet
    let f_chain : Array[Int] = []
    let mut x = meet
    while x != src && x >= 0 {
      f_chain.push(x)
      x = par_f[x]
    }
    unpacked.push(src)
    let mut prev = src
    for idx = f_chain.length() - 1; idx >= 0; idx = idx - 1 {
      let nxt = f_chain[idx]
      unpack_edge(ch, prev, nxt, mid_f[nxt], unpacked, 0)
      prev = nxt
    }
    // Reconstruct backward chain meet -> ... -> dst
    let mut cur = meet
    while cur != dst && cur >= 0 {
      let nxt = par_b[cur]
      if nxt < 0 {
        break
      }
      unpack_edge(ch, cur, nxt, mid_b[nxt], unpacked, 0)
      cur = nxt
    }
  }

  let mut ph = 14695981039346656037UL
  for i = 0; i < unpacked.length(); i = i + 1 {
    ph = fnv1a_u64(ph, unpacked[i].to_uint64())
  }
  {
    dist: best,
    settled_fwd: settled_f,
    settled_bwd: settled_b,
    path_len: unpacked.length(),
    path_hash: ph,
  }
}

pub fn baseline_dijkstra(g : RoadGraph, src : Int, dst : Int) -> Int {
  let dist = Array::make(g.n, INF)
  let pq : @priority_queue.PriorityQueue[HeapItem] = @priority_queue.PriorityQueue([])
  dist[src] = 0
  pq.push({ dist: 0, node: src })
  while !pq.is_empty() {
    let cur = pq.pop().unwrap()
    if cur.dist != dist[cur.node] {
      continue
    }
    if cur.node == dst {
      return cur.dist
    }
    let edges = g.fwd[cur.node]
    for i = 0; i < edges.length(); i = i + 1 {
      let e = edges[i]
      let nd = cur.dist + e.w
      if nd < dist[e.to] {
        dist[e.to] = nd
        pq.push({ dist: nd, node: e.to })
      }
    }
  }
  INF
}
