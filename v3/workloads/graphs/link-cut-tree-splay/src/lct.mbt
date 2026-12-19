// Sleator-Tarjan Link-Cut Tree API

struct LinkCutTree {
  nodes : Array[LctNode]
  stack : Array[LctNode]
}

struct PathStats {
  sum : Int64
  max_v : Int64
  xor_v : Int64
  max_id : Int
  len : Int
}

fn LinkCutTree::new(n : Int, init_vals : Array[Int64]) -> LinkCutTree {
  let nodes : Array[LctNode] = Array::new(capacity=n)
  for i = 0; i < n; i = i + 1 {
    nodes.push(LctNode::new(i, init_vals[i]))
  }
  { nodes, stack: Array::new(capacity=64) }
}

fn LinkCutTree::access_node(self : LinkCutTree, x : LctNode) -> LctNode? {
  let mut last : LctNode? = None
  let mut cur : LctNode? = Some(x)
  while !(cur is None) {
    let u = cur.unwrap()
    splay(u, self.stack)
    u.right = last
    u.pull_up()
    last = Some(u)
    cur = u.parent
  }
  splay(x, self.stack)
  last
}

fn LinkCutTree::make_root(self : LinkCutTree, u_id : Int) -> Unit {
  let u = self.nodes[u_id]
  ignore(self.access_node(u))
  u.toggle_rev()
  u.push_down()
}

fn LinkCutTree::find_root_node(self : LinkCutTree, x : LctNode) -> LctNode {
  ignore(self.access_node(x))
  let mut cur = x
  while true {
    cur.push_down()
    match cur.left {
      Some(l) => cur = l
      None => break
    }
  }
  splay(cur, self.stack)
  cur
}

fn LinkCutTree::find_root(self : LinkCutTree, u_id : Int) -> Int {
  self.find_root_node(self.nodes[u_id]).id
}

fn LinkCutTree::connected(self : LinkCutTree, u_id : Int, v_id : Int) -> Bool {
  if u_id == v_id {
    return true
  }
  let ru = self.find_root(u_id)
  let rv = self.find_root(v_id)
  ru == rv
}

fn LinkCutTree::link(self : LinkCutTree, u_id : Int, v_id : Int) -> Bool {
  if u_id == v_id {
    return false
  }
  self.make_root(u_id)
  let u = self.nodes[u_id]
  let v = self.nodes[v_id]
  if self.find_root_node(v).id == u_id {
    return false
  }
  u.parent = Some(v)
  true
}

fn LinkCutTree::cut(self : LinkCutTree, u_id : Int, v_id : Int) -> Bool {
  if u_id == v_id {
    return false
  }
  self.make_root(u_id)
  let u = self.nodes[u_id]
  let v = self.nodes[v_id]
  if self.find_root_node(v).id != u_id {
    return false
  }
  splay(v, self.stack)
  v.push_down()
  let ok = match v.left {
    Some(l) => {
      if l.id != u_id {
        false
      } else {
        u.push_down()
        (u.left is None) && (u.right is None)
      }
    }
    None => false
  }
  if !ok {
    return false
  }
  v.left = None
  u.parent = None
  v.pull_up()
  true
}

fn LinkCutTree::set_val(self : LinkCutTree, u_id : Int, new_val : Int64) -> Unit {
  let u = self.nodes[u_id]
  splay(u, self.stack)
  u.val = new_val
  u.pull_up()
}

fn LinkCutTree::query_path(self : LinkCutTree, u_id : Int, v_id : Int) -> PathStats {
  self.make_root(u_id)
  let v = self.nodes[v_id]
  ignore(self.access_node(v))
  { sum: v.sum, max_v: v.max_v, xor_v: v.xor_v, max_id: v.max_id, len: v.size }
}

fn LinkCutTree::lca(self : LinkCutTree, u_id : Int, v_id : Int, root_id : Int) -> Int {
  self.make_root(root_id)
  ignore(self.access_node(self.nodes[u_id]))
  match self.access_node(self.nodes[v_id]) {
    Some(anc) => anc.id
    None => root_id
  }
}
