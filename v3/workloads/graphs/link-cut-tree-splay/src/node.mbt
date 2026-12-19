// WasmGC Link-Cut Tree Node with path-sum, path-max (with argmax id),
// path-xor, subtree size, and lazy path-reversal flip flag.

struct LctNode {
  id : Int
  mut val : Int64
  mut sum : Int64
  mut max_v : Int64
  mut max_id : Int
  mut xor_v : Int64
  mut size : Int
  mut rev : Bool
  mut left : LctNode?
  mut right : LctNode?
  mut parent : LctNode?
}

fn LctNode::new(id : Int, val : Int64) -> LctNode {
  {
    id,
    val,
    sum: val,
    max_v: val,
    max_id: id,
    xor_v: val,
    size: 1,
    rev: false,
    left: None,
    right: None,
    parent: None,
  }
}

fn LctNode::is_root(self : LctNode) -> Bool {
  match self.parent {
    None => true
    Some(p) => {
      let is_left = match p.left {
        Some(l) => l.id == self.id
        None => false
      }
      let is_right = match p.right {
        Some(r) => r.id == self.id
        None => false
      }
      !is_left && !is_right
    }
  }
}

fn LctNode::toggle_rev(self : LctNode) -> Unit {
  self.rev = !self.rev
  let tmp = self.left
  self.left = self.right
  self.right = tmp
}

fn LctNode::push_down(self : LctNode) -> Unit {
  if self.rev {
    match self.left {
      Some(l) => l.toggle_rev()
      None => ()
    }
    match self.right {
      Some(r) => r.toggle_rev()
      None => ()
    }
    self.rev = false
  }
}

fn LctNode::pull_up(self : LctNode) -> Unit {
  let mut s = self.val
  let mut xv = self.val
  let mut sz = 1
  let mut mv = self.val
  let mut mid = self.id

  match self.left {
    Some(l) => {
      s = s + l.sum
      xv = xv ^ l.xor_v
      sz = sz + l.size
      if l.max_v > mv || (l.max_v == mv && l.max_id > mid) {
        mv = l.max_v
        mid = l.max_id
      }
    }
    None => ()
  }
  match self.right {
    Some(r) => {
      s = s + r.sum
      xv = xv ^ r.xor_v
      sz = sz + r.size
      if r.max_v > mv || (r.max_v == mv && r.max_id > mid) {
        mv = r.max_v
        mid = r.max_id
      }
    }
    None => ()
  }

  self.sum = s
  self.xor_v = xv
  self.size = sz
  self.max_v = mv
  self.max_id = mid
}
