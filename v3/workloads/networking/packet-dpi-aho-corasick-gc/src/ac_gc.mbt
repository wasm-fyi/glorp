///|
/// WasmGC Compressed Goto/Failure Aho-Corasick Streaming Automaton

pub fn fnv1a_init() -> UInt64 {
  14695981039346656037UL
}

///|
pub fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
pub fn fnv1a_int(h : UInt64, v : Int) -> UInt64 {
  (h ^ v.to_uint64()) * 1099511628211UL
}

///|
pub fn fnv1a_string(h : UInt64, s : String) -> UInt64 {
  let mut acc = h
  for i = 0; i < s.length(); i = i + 1 {
    acc = (acc ^ s[i].to_int().to_uint64()) * 1099511628211UL
  }
  acc
}

///|
pub enum L7Proto {
  ProtoUnknown
  ProtoTls
  ProtoHttp
  ProtoHttp2Grpc
  ProtoSsh
  ProtoBitTorrent
  ProtoMqtt
  ProtoRedis
  ProtoSmtp
  ProtoDns
}

///|
pub fn l7_proto_id(p : L7Proto) -> Int {
  match p {
    ProtoUnknown => 0
    ProtoTls => 1
    ProtoHttp => 2
    ProtoHttp2Grpc => 3
    ProtoSsh => 4
    ProtoBitTorrent => 5
    ProtoMqtt => 6
    ProtoRedis => 7
    ProtoSmtp => 8
    ProtoDns => 9
  }
}

///|
pub struct PatternSpec {
  rule_id : Int
  proto : L7Proto
  weight : Int
  pat_len : Int
  label : String
}

///|
pub struct AcEdge {
  ch : Int
  next : AcNode
}

///|
pub struct AcNode {
  id : Int
  depth : Int
  edges : Array[AcEdge]
  mut fast_table : Array[AcNode?]?
  mut fail : AcNode?
  mut dict_link : AcNode?
  matches : Array[PatternSpec]
}

///|
pub fn AcNode::new(id : Int, depth : Int) -> AcNode {
  {
    id,
    depth,
    edges: [],
    fast_table: None,
    fail: None,
    dict_link: None,
    matches: [],
  }
}

///|
fn AcNode::find_edge(self : AcNode, ch : Int) -> AcNode? {
  match self.fast_table {
    Some(tbl) => return tbl[ch]
    None => ()
  }
  // Binary search on sorted edges
  let mut lo = 0
  let mut hi = self.edges.length() - 1
  while lo <= hi {
    let mid = (lo + hi) >> 1
    let ec = self.edges[mid].ch
    if ec == ch {
      return Some(self.edges[mid].next)
    } else if ec < ch {
      lo = mid + 1
    } else {
      hi = mid - 1
    }
  }
  None
}

///|
fn AcNode::insert_edge_sorted(self : AcNode, ch : Int, child : AcNode) -> Unit {
  let mut idx = self.edges.length()
  for i = 0; i < self.edges.length(); i = i + 1 {
    if self.edges[i].ch > ch {
      idx = i
      break
    }
  }
  self.edges.push({ ch, next: child })
  let mut j = self.edges.length() - 1
  while j > idx {
    self.edges[j] = self.edges[j - 1]
    j = j - 1
  }
  self.edges[idx] = { ch, next: child }
}

///|
pub struct AcHit {
  rule_id : Int
  proto : L7Proto
  weight : Int
  end_offset : Int
  start_offset : Int
}

///|
pub struct AcAutomaton {
  root : AcNode
  all_nodes : Array[AcNode]
  mut compiled : Bool
}

///|
pub fn AcAutomaton::new() -> AcAutomaton {
  let root = AcNode::new(0, 0)
  { root, all_nodes: [root], compiled: false }
}

///|
pub fn AcAutomaton::add_pattern(
  self : AcAutomaton,
  pat : Array[Byte],
  rule_id : Int,
  proto : L7Proto,
  weight : Int,
  label : String,
) -> Unit {
  let mut cur = self.root
  for i = 0; i < pat.length(); i = i + 1 {
    let c = pat[i].to_int() & 0xff
    match cur.find_edge(c) {
      Some(nx) => cur = nx
      None => {
        let nx = AcNode::new(self.all_nodes.length(), cur.depth + 1)
        self.all_nodes.push(nx)
        cur.insert_edge_sorted(c, nx)
        cur = nx
      }
    }
  }
  cur.matches.push({ rule_id, proto, weight, pat_len: pat.length(), label })
  self.compiled = false
}

///|
pub fn AcAutomaton::compile(self : AcAutomaton) -> Unit {
  let q : @deque.Deque[AcNode] = @deque.Deque([], capacity=128)
  // Build 256-entry direct transition table on root for O(1) cold dispatch
  let root_tbl : Array[AcNode?] = Array::make(256, None)
  for i = 0; i < self.root.edges.length(); i = i + 1 {
    let e = self.root.edges[i]
    root_tbl[e.ch] = Some(e.next)
    e.next.fail = Some(self.root)
    q.push_back(e.next)
  }
  self.root.fast_table = Some(root_tbl)
  self.root.fail = Some(self.root)

  while !q.is_empty() {
    match q.pop_front() {
      Some(u) => {
        // Compress high-fanout depth-1 nodes into 256-entry lookup tables too
        if u.depth == 1 && u.edges.length() >= 4 {
          let tbl : Array[AcNode?] = Array::make(256, None)
          for i = 0; i < u.edges.length(); i = i + 1 {
            tbl[u.edges[i].ch] = Some(u.edges[i].next)
          }
          u.fast_table = Some(tbl)
        }
        for i = 0; i < u.edges.length(); i = i + 1 {
          let e = u.edges[i]
          let v = e.next
          let mut f = match u.fail {
            Some(fn_node) => fn_node
            None => self.root
          }
          while f.id != 0 && f.find_edge(e.ch) is None {
            f = match f.fail {
              Some(fn_node) => fn_node
              None => self.root
            }
          }
          let target_fail = match f.find_edge(e.ch) {
            Some(nx) => nx
            None => self.root
          }
          v.fail = Some(target_fail)
          v.dict_link = if target_fail.matches.length() > 0 {
            Some(target_fail)
          } else {
            target_fail.dict_link
          }
          q.push_back(v)
        }
      }
      None => break
    }
  }
  self.compiled = true
}

///|
pub struct AcCursor {
  mut state : AcNode
  mut stream_pos : Int
}

///|
pub fn AcCursor::new(automaton : AcAutomaton) -> AcCursor {
  { state: automaton.root, stream_pos: 0 }
}

///|
pub fn AcCursor::step_chunk(
  self : AcCursor,
  automaton : AcAutomaton,
  chunk : Array[Byte],
) -> Array[AcHit] {
  let hits : Array[AcHit] = []
  let mut cur = self.state
  for i = 0; i < chunk.length(); i = i + 1 {
    let ch = chunk[i].to_int() & 0xff
    while cur.id != 0 && cur.find_edge(ch) is None {
      cur = match cur.fail {
        Some(f) => f
        None => automaton.root
      }
    }
    cur = match cur.find_edge(ch) {
      Some(nx) => nx
      None => automaton.root
    }
    let end_off = self.stream_pos + i + 1
    // Direct matches at cur
    for m = 0; m < cur.matches.length(); m = m + 1 {
      let spec = cur.matches[m]
      hits.push({
        rule_id: spec.rule_id,
        proto: spec.proto,
        weight: spec.weight,
        end_offset: end_off,
        start_offset: end_off - spec.pat_len,
      })
    }
    // Dictionary suffix link matches
    let mut dl = cur.dict_link
    while true {
      match dl {
        None => break
        Some(dnode) => {
          for m = 0; m < dnode.matches.length(); m = m + 1 {
            let spec = dnode.matches[m]
            hits.push({
              rule_id: spec.rule_id,
              proto: spec.proto,
              weight: spec.weight,
              end_offset: end_off,
              start_offset: end_off - spec.pat_len,
            })
          }
          dl = dnode.dict_link
        }
      }
    }
  }
  self.state = cur
  self.stream_pos = self.stream_pos + chunk.length()
  hits
}
