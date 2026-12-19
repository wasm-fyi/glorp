// O(1) Doubly-Linked Per-Vertex Per-Level Edge Lists & Edge Records

struct EdgeRec {
  id : Int
  u : Int
  v : Int
  mut level : Int
  mut is_tree : Bool
  mut alive : Bool
  ett_uv : Array[EttNode?]
  ett_vu : Array[EttNode?]
  mut adj_u : AdjNode?
  mut adj_v : AdjNode?
}

struct AdjNode {
  edge : EdgeRec
  vertex : Int
  mut prev : AdjNode?
  mut next : AdjNode?
  mut attached : Bool
}

struct AdjList {
  mut head : AdjNode?
  mut count : Int
}

fn AdjList::new() -> AdjList {
  { head: None, count: 0 }
}

fn AdjList::is_nonempty(self : AdjList) -> Bool {
  self.count > 0
}

fn AdjList::push_front(self : AdjList, node : AdjNode) -> Unit {
  if node.attached {
    abort("AdjNode already attached to a list")
  }
  node.prev = None
  node.next = self.head
  match self.head {
    Some(h) => h.prev = Some(node)
    None => ()
  }
  self.head = Some(node)
  node.attached = true
  self.count = self.count + 1
}

fn AdjList::remove(self : AdjList, node : AdjNode) -> Unit {
  if !node.attached {
    abort("AdjNode not attached to any list")
  }
  let p = node.prev
  let nx = node.next
  match p {
    Some(pn) => pn.next = nx
    None => self.head = nx
  }
  match nx {
    Some(nn) => nn.prev = p
    None => ()
  }
  node.prev = None
  node.next = None
  node.attached = false
  self.count = self.count - 1
}

fn EdgeRec::new(id : Int, u : Int, v : Int, max_levels : Int) -> EdgeRec {
  let ett_uv : Array[EttNode?] = Array::make(max_levels, None)
  let ett_vu : Array[EttNode?] = Array::make(max_levels, None)
  let rec : EdgeRec = {
    id,
    u,
    v,
    level: 0,
    is_tree: false,
    alive: true,
    ett_uv,
    ett_vu,
    adj_u: None,
    adj_v: None,
  }
  rec.adj_u = Some({ edge: rec, vertex: u, prev: None, next: None, attached: false })
  rec.adj_v = Some({ edge: rec, vertex: v, prev: None, next: None, attached: false })
  rec
}
