// Reference BFS Connectivity Oracle using moonbitlang/core/deque + hashmap
// Verifies HDT component counts, pairwise connectivity, and component sizes.

struct RefGraph {
  n : Int
  adj : Array[@hashmap.HashMap[Int, Bool]]
}

fn RefGraph::new(n : Int) -> RefGraph {
  let adj : Array[@hashmap.HashMap[Int, Bool]] = Array::new(capacity=n)
  for i = 0; i < n; i = i + 1 {
    adj.push(@hashmap.new(capacity=8))
  }
  { n, adj }
}

fn RefGraph::insert_edge(self : RefGraph, u : Int, v : Int) -> Unit {
  if u == v {
    return
  }
  self.adj[u].set(v, true)
  self.adj[v].set(u, true)
}

fn RefGraph::delete_edge(self : RefGraph, u : Int, v : Int) -> Unit {
  if u == v {
    return
  }
  self.adj[u].remove(v)
  self.adj[v].remove(u)
}

fn RefGraph::verify_against(self : RefGraph, hdt : HdtDynCon, rng : Rng) -> UInt64 {
  let n = self.n
  let comp_id : Array[Int] = Array::make(n, -1)
  let comp_sz : Array[Int] = Array::new(capacity=n)
  let q : @deque.Deque[Int] = @deque.new(capacity=n)
  let mut num_comps = 0

  for s = 0; s < n; s = s + 1 {
    if comp_id[s] != -1 {
      continue
    }
    let cid = num_comps
    num_comps = num_comps + 1
    comp_id[s] = cid
    q.push_back(s)
    let mut sz = 0
    while !q.is_empty() {
      let cur = q.pop_front().unwrap()
      sz = sz + 1
      self.adj[cur].each(fn(nb, _present) {
        if comp_id[nb] == -1 {
          comp_id[nb] = cid
          q.push_back(nb)
        }
      })
    }
    comp_sz.push(sz)
  }

  if num_comps != hdt.components {
    abort("HDT component count mismatch against BFS oracle")
  }

  let mut h : UInt64 = num_comps.to_uint64()
  // Check component size of every vertex
  for v = 0; v < n; v = v + 1 {
    let expected_sz = comp_sz[comp_id[v]]
    let got_sz = hdt.component_size(v)
    if got_sz != expected_sz {
      abort("HDT component_size mismatch against BFS oracle")
    }
    h = mix64(h, got_sz.to_uint64())
  }

  // Check 128 random vertex pairs
  for _i = 0; _i < 128; _i = _i + 1 {
    let u = rng.next_int(n)
    let v = rng.next_int(n)
    let exp_conn = comp_id[u] == comp_id[v]
    let got_conn = hdt.connected(u, v)
    if got_conn != exp_conn {
      abort("HDT connected(u, v) mismatch against BFS oracle")
    }
    h = mix64(h, if got_conn { 1UL } else { 0UL })
  }

  h
}
