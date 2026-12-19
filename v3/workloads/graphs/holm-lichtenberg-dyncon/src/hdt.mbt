// Holm-de Lichtenberg-Thorup (HDT) O(log^2 N) Amortized Dynamic Connectivity Engine
//
// Maintains nested spanning forests F_0 >= F_1 >= ... >= F_{L-1} where every
// connected component at level i has at most N / 2^i vertices.

struct HdtStats {
  mut inserts : Int
  mut deletes : Int
  mut queries : Int
  mut tree_promotions : Int
  mut nontree_promotions : Int
  mut replacements_found : Int
  mut max_level_reached : Int
}

fn HdtStats::new() -> HdtStats {
  {
    inserts: 0,
    deletes: 0,
    queries: 0,
    tree_promotions: 0,
    nontree_promotions: 0,
    replacements_found: 0,
    max_level_reached: 0,
  }
}

struct HdtDynCon {
  n : Int
  max_levels : Int
  forests : Array[EttForest]
  tree_adj : Array[Array[AdjList]]
  nontree_adj : Array[Array[AdjList]]
  edges : @hashmap.HashMap[Int64, EdgeRec]
  mut next_edge_id : Int
  mut components : Int
  stats : HdtStats
}

fn compute_max_levels(n : Int) -> Int {
  let mut lv = 1
  let mut p = 1
  while p < n {
    p = p * 2
    lv = lv + 1
  }
  lv + 2
}

fn HdtDynCon::new(n : Int, seed : UInt64) -> HdtDynCon {
  let max_levels = compute_max_levels(n)
  let forests : Array[EttForest] = Array::new(capacity=max_levels)
  let tree_adj : Array[Array[AdjList]] = Array::new(capacity=max_levels)
  let nontree_adj : Array[Array[AdjList]] = Array::new(capacity=max_levels)

  for lvl = 0; lvl < max_levels; lvl = lvl + 1 {
    let fseed = mix64(seed, (lvl + 1).to_uint64())
    forests.push(EttForest::new(n, fseed))
    let ta : Array[AdjList] = Array::new(capacity=n)
    let nta : Array[AdjList] = Array::new(capacity=n)
    for v = 0; v < n; v = v + 1 {
      ta.push(AdjList::new())
      nta.push(AdjList::new())
    }
    tree_adj.push(ta)
    nontree_adj.push(nta)
  }

  {
    n,
    max_levels,
    forests,
    tree_adj,
    nontree_adj,
    edges: @hashmap.new(capacity=n * 4),
    next_edge_id: 1,
    components: n,
    stats: HdtStats::new(),
  }
}

fn HdtDynCon::sync_vertex_flags(self : HdtDynCon, lvl : Int, v : Int) -> Unit {
  let ht = self.tree_adj[lvl][v].is_nonempty()
  let hnt = self.nontree_adj[lvl][v].is_nonempty()
  self.forests[lvl].update_vertex_flags(v, ht, hnt)
}

fn HdtDynCon::attach_edge_lists(self : HdtDynCon, e : EdgeRec) -> Unit {
  let lvl = e.level
  let au = e.adj_u.unwrap()
  let av = e.adj_v.unwrap()
  if e.is_tree {
    self.tree_adj[lvl][e.u].push_front(au)
    self.tree_adj[lvl][e.v].push_front(av)
  } else {
    self.nontree_adj[lvl][e.u].push_front(au)
    self.nontree_adj[lvl][e.v].push_front(av)
  }
  self.sync_vertex_flags(lvl, e.u)
  self.sync_vertex_flags(lvl, e.v)
}

fn HdtDynCon::detach_edge_lists(self : HdtDynCon, e : EdgeRec) -> Unit {
  let lvl = e.level
  let au = e.adj_u.unwrap()
  let av = e.adj_v.unwrap()
  if e.is_tree {
    self.tree_adj[lvl][e.u].remove(au)
    self.tree_adj[lvl][e.v].remove(av)
  } else {
    self.nontree_adj[lvl][e.u].remove(au)
    self.nontree_adj[lvl][e.v].remove(av)
  }
  self.sync_vertex_flags(lvl, e.u)
  self.sync_vertex_flags(lvl, e.v)
}

fn HdtDynCon::link_edge_at_level(self : HdtDynCon, e : EdgeRec, lvl : Int) -> Unit {
  let (e_uv, e_vu) = self.forests[lvl].link(e.u, e.v)
  e.ett_uv[lvl] = Some(e_uv)
  e.ett_vu[lvl] = Some(e_vu)
}

fn HdtDynCon::cut_edge_at_level(self : HdtDynCon, e : EdgeRec, lvl : Int) -> Unit {
  let e_uv = e.ett_uv[lvl].unwrap()
  let e_vu = e.ett_vu[lvl].unwrap()
  self.forests[lvl].cut(e_uv, e_vu)
  e.ett_uv[lvl] = None
  e.ett_vu[lvl] = None
}

fn HdtDynCon::connected(self : HdtDynCon, u : Int, v : Int) -> Bool {
  self.stats.queries = self.stats.queries + 1
  self.forests[0].connected(u, v)
}

fn HdtDynCon::component_size(self : HdtDynCon, u : Int) -> Int {
  self.stats.queries = self.stats.queries + 1
  self.forests[0].component_size(u)
}

fn HdtDynCon::has_edge(self : HdtDynCon, u : Int, v : Int) -> Bool {
  if u == v {
    return false
  }
  self.edges.contains(edge_key(u, v))
}

fn HdtDynCon::insert_edge(self : HdtDynCon, u0 : Int, v0 : Int) -> Bool {
  if u0 == v0 {
    return false
  }
  let (u, v) = if u0 < v0 { (u0, v0) } else { (v0, u0) }
  let key = edge_key(u, v)
  if self.edges.contains(key) {
    return false
  }

  self.stats.inserts = self.stats.inserts + 1
  let eid = self.next_edge_id
  self.next_edge_id = eid + 1
  let rec = EdgeRec::new(eid, u, v, self.max_levels)
  self.edges.set(key, rec)

  if !self.forests[0].connected(u, v) {
    rec.is_tree = true
    rec.level = 0
    self.link_edge_at_level(rec, 0)
    self.attach_edge_lists(rec)
    self.components = self.components - 1
  } else {
    rec.is_tree = false
    rec.level = 0
    self.attach_edge_lists(rec)
  }
  true
}

fn HdtDynCon::delete_edge(self : HdtDynCon, u0 : Int, v0 : Int) -> Bool {
  if u0 == v0 {
    return false
  }
  let (u, v) = if u0 < v0 { (u0, v0) } else { (v0, u0) }
  let key = edge_key(u, v)
  let rec = match self.edges.get(key) {
    None => return false
    Some(r) => r
  }
  self.edges.remove(key)
  rec.alive = false
  self.stats.deletes = self.stats.deletes + 1

  if !rec.is_tree {
    self.detach_edge_lists(rec)
    return true
  }

  // Tree edge deletion: detach from level lists and cut from F_0 .. F_{lvl}
  let orig_lvl = rec.level
  self.detach_edge_lists(rec)
  for i = 0; i <= orig_lvl; i = i + 1 {
    self.cut_edge_at_level(rec, i)
  }
  self.components = self.components + 1

  // Replacement search descending levels i = orig_lvl .. 0
  let mut lvl = orig_lvl
  let mut replaced = false
  while lvl >= 0 && !replaced {
    let sz_u = self.forests[lvl].component_size(u)
    let sz_v = self.forests[lvl].component_size(v)
    let small_v = if sz_u <= sz_v { u } else { v }
    let next_lvl = lvl + 1

    // Phase A: Promote all level-`lvl` tree edges inside the smaller component T_small
    // Since |T_small| <= |T_orig| / 2, level invariant |C| <= N / 2^(lvl+1) holds!
    while true {
      let x = self.forests[lvl].find_tree_marked_vertex(small_v)
      if x < 0 {
        break
      }
      let head_node = self.tree_adj[lvl][x].head.unwrap()
      let te = head_node.edge
      self.detach_edge_lists(te)
      if next_lvl < self.max_levels {
        te.level = next_lvl
        self.link_edge_at_level(te, next_lvl)
        self.attach_edge_lists(te)
        self.stats.tree_promotions = self.stats.tree_promotions + 1
        if next_lvl > self.stats.max_level_reached {
          self.stats.max_level_reached = next_lvl
        }
      } else {
        abort("HDT exceeded max_levels bound")
      }
    }

    // Phase B: Scan level-`lvl` non-tree edges incident to T_small for a replacement
    while !replaced {
      let x = self.forests[lvl].find_nontree_marked_vertex(small_v)
      if x < 0 {
        break
      }
      let head_node = self.nontree_adj[lvl][x].head.unwrap()
      let ne = head_node.edge
      self.detach_edge_lists(ne)

      if !self.forests[lvl].connected(ne.u, ne.v) {
        // Found a valid replacement edge reconnecting T_u and T_v!
        ne.is_tree = true
        ne.level = lvl
        for j = 0; j <= lvl; j = j + 1 {
          self.link_edge_at_level(ne, j)
        }
        self.attach_edge_lists(ne)
        self.components = self.components - 1
        self.stats.replacements_found = self.stats.replacements_found + 1
        replaced = true
      } else {
        // Both endpoints are inside T_small: promote non-tree edge to lvl + 1
        if next_lvl < self.max_levels {
          ne.level = next_lvl
          self.attach_edge_lists(ne)
          self.stats.nontree_promotions = self.stats.nontree_promotions + 1
          if next_lvl > self.stats.max_level_reached {
            self.stats.max_level_reached = next_lvl
          }
        } else {
          abort("HDT non-tree promotion exceeded max_levels")
        }
      }
    }

    lvl = lvl - 1
  }

  true
}
