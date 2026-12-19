///|
pub struct GraphDigest {
  node_count : Int
  edge_count : Int
  subgraph_count : Int
  mut roots : Int
  mut sinks : Int
  mut max_sg_depth : Int
  mut back_edges : Int
  mut hash : UInt64
}

///|
pub fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = (h ^ v) * 0x9e3779b97f4a7c15UL
  x = x ^ (x >> 30)
  x * 0xbf58476d1ce4e5b9UL
}

///|
fn hash_str(s : String) -> UInt64 {
  let mut h = 14695981039346656037UL
  for i = 0; i < s.length(); i = i + 1 {
    h = (h ^ s[i].to_uint64()) * 1099511628211UL
  }
  h
}

///|
fn shape_code(sh : NodeShape) -> UInt64 {
  match sh {
    DefaultShape => 0UL
    Rect => 1UL
    RoundRect => 2UL
    Stadium => 3UL
    Subroutine => 4UL
    Cylinder => 5UL
    Circle => 6UL
    Diamond => 7UL
    Hexagon => 8UL
    Parallelogram => 9UL
  }
}

///|
fn edge_code(st : EdgeStyle) -> UInt64 {
  match st {
    SolidArrow => 1UL
    OpenLink => 2UL
    DottedArrow => 3UL
    DottedLink => 4UL
    ThickArrow => 5UL
    ThickLink => 6UL
    BiArrow => 7UL
  }
}

///|
fn sg_depth(fc : Flowchart, id : Int) -> Int {
  let mut d = 0
  let mut cur = id
  while cur >= 0 && cur < fc.subgraphs.length() {
    d += 1
    cur = fc.subgraphs[cur].parent_id
  }
  d
}

///|
pub fn analyze_flowchart(fc : Flowchart) -> GraphDigest {
  let dg : GraphDigest = {
    node_count: fc.nodes.length(),
    edge_count: fc.edges.length(),
    subgraph_count: fc.subgraphs.length(),
    roots: 0,
    sinks: 0,
    max_sg_depth: 0,
    back_edges: 0,
    hash: 14695981039346656037UL,
  }

  for i = 0; i < fc.subgraphs.length(); i = i + 1 {
    let sg = fc.subgraphs[i]
    let d = sg_depth(fc, sg.id)
    if d > dg.max_sg_depth {
      dg.max_sg_depth = d
    }
    dg.hash = mix64(
      dg.hash,
      hash_str(sg.name) ^ hash_str(sg.title) ^ (sg.node_ids.length().to_uint64() << 12),
    )
  }

  for i = 0; i < fc.nodes.length(); i = i + 1 {
    let nd = fc.nodes[i]
    if nd.in_edges.length() == 0 {
      dg.roots += 1
    }
    if nd.out_edges.length() == 0 {
      dg.sinks += 1
    }
    dg.hash = mix64(
      dg.hash,
      hash_str(nd.id) ^
      hash_str(nd.label) ^
      shape_code(nd.shape) ^
      (nd.classes.length().to_uint64() << 8),
    )
  }

  for i = 0; i < fc.edges.length(); i = i + 1 {
    let e = fc.edges[i]
    dg.hash = mix64(
      dg.hash,
      hash_str(e.src.id) ^
      hash_str(e.dst.id) ^
      hash_str(e.label) ^
      edge_code(e.style) ^
      (e.length_rank.to_uint64() << 4),
    )
  }

  // DFS cycle/back-edge counter
  let state : Array[Int] = Array::make(fc.nodes.length(), 0)
  fn dfs(u : Node, state : Array[Int], dg : GraphDigest) -> Unit {
    state[u.idx] = 1
    for j = 0; j < u.out_edges.length(); j = j + 1 {
      let v = u.out_edges[j].dst
      if state[v.idx] == 1 {
        dg.back_edges += 1
      } else if state[v.idx] == 0 {
        dfs(v, state, dg)
      }
    }
    state[u.idx] = 2
  }
  for i = 0; i < fc.nodes.length(); i = i + 1 {
    if state[i] == 0 {
      dfs(fc.nodes[i], state, dg)
    }
  }
  dg
}
