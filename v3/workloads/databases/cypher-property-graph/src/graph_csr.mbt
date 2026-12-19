// ============================================================================
// Typed WasmGC Property Graph + Compressed Sparse Row (CSR) Adjacency Indices
// ============================================================================

priv enum PropVal {
  PNull
  PBool(Bool)
  PInt(Int64)
  PStr(String)
}

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn hash_str(s : String) -> UInt64 {
  let mut h = 14695981039346656037UL
  for i = 0; i < s.length(); i = i + 1 {
    h = fnv_mix(h, s[i].to_int().to_uint64())
  }
  h
}

fn hash_prop(p : PropVal) -> UInt64 {
  match p {
    PNull => 0UL
    PBool(b) => if b { 11UL } else { 13UL }
    PInt(x) => fnv_mix(29UL, x.reinterpret_as_uint64())
    PStr(s) => fnv_mix(47UL, hash_str(s))
  }
}

fn prop_eq(a : PropVal, b : PropVal) -> Bool {
  match (a, b) {
    (PNull, PNull) => true
    (PBool(x), PBool(y)) => x == y
    (PInt(x), PInt(y)) => x == y
    (PStr(x), PStr(y)) => x == y
    _ => false
  }
}

fn prop_cmp(a : PropVal, b : PropVal) -> Int {
  match (a, b) {
    (PInt(x), PInt(y)) => if x < y { -1 } else if x > y { 1 } else { 0 }
    (PStr(x), PStr(y)) => if x < y { -1 } else if x > y { 1 } else { 0 }
    (PBool(x), PBool(y)) => {
      let xi = if x { 1 } else { 0 }
      let yi = if y { 1 } else { 0 }
      if xi < yi { -1 } else if xi > yi { 1 } else { 0 }
    }
    _ => 0
  }
}

priv struct Vertex {
  id : Int
  labels : Array[String]
  props : @hashmap.HashMap[String, PropVal]
}

fn Vertex::has_label(self : Vertex, lbl : String) -> Bool {
  if lbl == "" {
    return true
  }
  for i = 0; i < self.labels.length(); i = i + 1 {
    if self.labels[i] == lbl {
      return true
    }
  }
  false
}

priv struct Edge {
  id : Int
  src : Int
  dst : Int
  rel_type : String
  props : @hashmap.HashMap[String, PropVal]
}

priv struct CsrAdj {
  offsets : FixedArray[Int]
  nbrs : FixedArray[Int]
  eids : FixedArray[Int]
}

priv struct PropertyGraph {
  vertices : Array[Vertex]
  edges : Array[Edge]
  label_index : @hashmap.HashMap[String, Array[Int]]
  out_csr : @hashmap.HashMap[String, CsrAdj]
  in_csr : @hashmap.HashMap[String, CsrAdj]
}

fn PropertyGraph::new() -> PropertyGraph {
  {
    vertices: [],
    edges: [],
    label_index: @hashmap.from_array([]),
    out_csr: @hashmap.from_array([]),
    in_csr: @hashmap.from_array([]),
  }
}

fn PropertyGraph::add_vertex(
  self : PropertyGraph,
  labels : Array[String],
  props : Array[(String, PropVal)],
) -> Int {
  let id = self.vertices.length()
  let pm : @hashmap.HashMap[String, PropVal] = @hashmap.from_array([])
  for i = 0; i < props.length(); i = i + 1 {
    let (k, v) = props[i]
    pm.set(k, v)
  }
  self.vertices.push({ id, labels, props: pm })
  for i = 0; i < labels.length(); i = i + 1 {
    let lbl = labels[i]
    match self.label_index.get(lbl) {
      Some(arr) => arr.push(id)
      None => self.label_index.set(lbl, [id])
    }
  }
  id
}

fn PropertyGraph::add_edge(
  self : PropertyGraph,
  src : Int,
  dst : Int,
  rel_type : String,
  props : Array[(String, PropVal)],
) -> Int {
  let id = self.edges.length()
  let pm : @hashmap.HashMap[String, PropVal] = @hashmap.from_array([])
  for i = 0; i < props.length(); i = i + 1 {
    let (k, v) = props[i]
    pm.set(k, v)
  }
  self.edges.push({ id, src, dst, rel_type, props: pm })
  id
}

fn build_csr_for_edges(
  n_verts : Int,
  pairs : Array[(Int, Int, Int)], // (u, v, edge_id)
) -> CsrAdj {
  let deg = FixedArray::make(n_verts, 0)
  for i = 0; i < pairs.length(); i = i + 1 {
    let (u, _, _) = pairs[i]
    deg[u] = deg[u] + 1
  }
  let offsets = FixedArray::make(n_verts + 1, 0)
  for i = 0; i < n_verts; i = i + 1 {
    offsets[i + 1] = offsets[i] + deg[i]
  }
  let m = pairs.length()
  let nbrs = FixedArray::make(m, 0)
  let eids = FixedArray::make(m, 0)
  let cursor = FixedArray::make(n_verts, 0)
  for i = 0; i < n_verts; i = i + 1 {
    cursor[i] = offsets[i]
  }
  for i = 0; i < m; i = i + 1 {
    let (u, v, eid) = pairs[i]
    let pos = cursor[u]
    nbrs[pos] = v
    eids[pos] = eid
    cursor[u] = pos + 1
  }
  { offsets, nbrs, eids }
}

fn PropertyGraph::build_csr(self : PropertyGraph) -> Unit {
  let n = self.vertices.length()
  let grouped_out : @hashmap.HashMap[String, Array[(Int, Int, Int)]] = @hashmap.from_array([])
  let grouped_in : @hashmap.HashMap[String, Array[(Int, Int, Int)]] = @hashmap.from_array([])
  let all_out : Array[(Int, Int, Int)] = []
  let all_in : Array[(Int, Int, Int)] = []

  for i = 0; i < self.edges.length(); i = i + 1 {
    let e = self.edges[i]
    all_out.push((e.src, e.dst, e.id))
    all_in.push((e.dst, e.src, e.id))
    match grouped_out.get(e.rel_type) {
      Some(arr) => arr.push((e.src, e.dst, e.id))
      None => grouped_out.set(e.rel_type, [(e.src, e.dst, e.id)])
    }
    match grouped_in.get(e.rel_type) {
      Some(arr) => arr.push((e.dst, e.src, e.id))
      None => grouped_in.set(e.rel_type, [(e.dst, e.src, e.id)])
    }
  }

  self.out_csr.set("*", build_csr_for_edges(n, all_out))
  self.in_csr.set("*", build_csr_for_edges(n, all_in))
  grouped_out.each(fn(rt, arr) { self.out_csr.set(rt, build_csr_for_edges(n, arr)) })
  grouped_in.each(fn(rt, arr) { self.in_csr.set(rt, build_csr_for_edges(n, arr)) })
}
