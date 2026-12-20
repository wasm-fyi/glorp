///|
pub struct GssLink {
  target : GssNode
  label : SppfNode
}

///|
pub struct GssNode {
  id : Int
  state : Int
  level : Int
  links : Array[GssLink]
}

///|
pub struct GssGraph {
  mut next_id : Int
  mut merge_count : Int
  mut link_count : Int
  frontiers : Array[@hashmap.HashMap[Int, GssNode]]
}

///|
pub fn GssGraph::new(num_tokens : Int) -> GssGraph {
  let frontiers : Array[@hashmap.HashMap[Int, GssNode]] = []
  for _i = 0; _i <= num_tokens; _i = _i + 1 {
    frontiers.push(@hashmap.new())
  }
  { next_id: 0, merge_count: 0, link_count: 0, frontiers }
}

///|
pub fn GssGraph::get_or_create_node(
  self : GssGraph,
  level : Int,
  state : Int,
) -> (GssNode, Bool) {
  let f = self.frontiers[level]
  match f.get(state) {
    Some(existing) => {
      self.merge_count += 1
      (existing, false)
    }
    None => {
      let node : GssNode = { id: self.next_id, state, level, links: [] }
      self.next_id += 1
      f.set(state, node)
      (node, true)
    }
  }
}

///|
pub fn GssGraph::has_link(from : GssNode, to : GssNode, label : SppfNode) -> Bool {
  for lk in from.links {
    if lk.target.id == to.id && lk.label.id == label.id {
      return true
    }
  }
  false
}

///|
pub fn GssGraph::add_link(
  self : GssGraph,
  from : GssNode,
  to : GssNode,
  label : SppfNode,
) -> Bool {
  if GssGraph::has_link(from, to, label) {
    return false
  }
  from.links.push({ target: to, label })
  self.link_count += 1
  true
}

///|
/// Enumerates all ancestor paths of length `k` backward from `start`.
/// Returns `(ancestor_node, sppf_children_left_to_right)`.
pub fn collect_gss_paths(
  start : GssNode,
  k : Int,
) -> Array[(GssNode, Array[SppfNode])] {
  let results : Array[(GssNode, Array[SppfNode])] = []
  if k == 0 {
    results.push((start, []))
    return results
  }
  let acc : Array[SppfNode] = []
  fn dfs(
    cur : GssNode,
    rem : Int,
    acc : Array[SppfNode],
    results : Array[(GssNode, Array[SppfNode])],
  ) -> Unit {
    if rem == 0 {
      let children : Array[SppfNode] = []
      let mut i = acc.length() - 1
      while i >= 0 {
        children.push(acc[i])
        i -= 1
      }
      results.push((cur, children))
      return
    }
    for lk in cur.links {
      acc.push(lk.label)
      dfs(lk.target, rem - 1, acc, results)
      let _ = acc.pop()
    }
  }
  dfs(start, k, acc, results)
  results
}
