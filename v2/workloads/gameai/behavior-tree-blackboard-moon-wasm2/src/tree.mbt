///|
#derive(Eq)
pub enum NodeStatus {
  Success
  Failure
  Running
}

///|
pub enum NodeKind {
  ReactiveSequence
  MemSequence
  ReactiveSelector
  Parallel(Int, Int) // (req_success, req_failure)
  Inverter
  Succeeder
  Cooldown(Int)
  Timeout(Int)
  Repeater(Int)
  Condition(Int)
  Action(Int)
}

///|
pub struct BtNode {
  kind : NodeKind
  child_starts : Array[Int] // pre-order indices of direct children
  end_idx : Int             // exclusive end index of subtree in flat array
}

///|
pub struct BtRuntime {
  nodes : Array[BtNode]
  mem_child : Array[Int]       // running child slot for MemSequence
  cooldown_until : Array[Int]  // tick until cooldown expires
  active_ticks : Array[Int]    // running tick count for Timeout / Repeater
  repeat_done : Array[Int]
  mut tick_num : Int
}

///|
pub fn BtRuntime::new(nodes : Array[BtNode]) -> BtRuntime {
  let n = nodes.length()
  {
    nodes,
    mem_child: Array::make(n, 0),
    cooldown_until: Array::make(n, 0),
    active_ticks: Array::make(n, 0),
    repeat_done: Array::make(n, 0),
    tick_num: 0,
  }
}

///|
fn BtRuntime::halt_subtree(self : BtRuntime, idx : Int) -> Unit {
  let end_i = self.nodes[idx].end_idx
  for i = idx; i < end_i; i = i + 1 {
    self.mem_child[i] = 0
    self.active_ticks[i] = 0
    self.repeat_done[i] = 0
  }
}

///|
pub fn BtRuntime::tick(
  self : BtRuntime,
  bb : Blackboard,
  eval_cond : (Int, Blackboard) -> Bool,
  exec_action : (Int, Blackboard) -> NodeStatus,
) -> NodeStatus {
  self.tick_num = self.tick_num + 1
  if self.nodes.is_empty() {
    return Failure
  }
  self.eval_node(0, bb, eval_cond, exec_action)
}

///|
fn BtRuntime::eval_node(
  self : BtRuntime,
  idx : Int,
  bb : Blackboard,
  eval_cond : (Int, Blackboard) -> Bool,
  exec_action : (Int, Blackboard) -> NodeStatus,
) -> NodeStatus {
  let node = self.nodes[idx]
  match node.kind {
    Condition(cid) => if eval_cond(cid, bb) { Success } else { Failure }
    Action(aid) => exec_action(aid, bb)
    Inverter => {
      if node.child_starts.is_empty() {
        return Failure
      }
      let st = self.eval_node(node.child_starts[0], bb, eval_cond, exec_action)
      match st {
        Success => Failure
        Failure => Success
        Running => Running
      }
    }
    Succeeder => {
      if !node.child_starts.is_empty() {
        let _ = self.eval_node(node.child_starts[0], bb, eval_cond, exec_action)
      }
      Success
    }
    Cooldown(cd) => {
      if self.tick_num < self.cooldown_until[idx] {
        return Failure
      }
      if node.child_starts.is_empty() {
        return Failure
      }
      let st = self.eval_node(node.child_starts[0], bb, eval_cond, exec_action)
      if st == Success {
        self.cooldown_until[idx] = self.tick_num + cd
      }
      st
    }
    Timeout(limit) => {
      if node.child_starts.is_empty() {
        return Failure
      }
      let st = self.eval_node(node.child_starts[0], bb, eval_cond, exec_action)
      if st == Running {
        self.active_ticks[idx] = self.active_ticks[idx] + 1
        if self.active_ticks[idx] >= limit {
          self.halt_subtree(node.child_starts[0])
          self.active_ticks[idx] = 0
          return Failure
        }
        Running
      } else {
        self.active_ticks[idx] = 0
        st
      }
    }
    Repeater(max_reps) => {
      if node.child_starts.is_empty() {
        return Success
      }
      let st = self.eval_node(node.child_starts[0], bb, eval_cond, exec_action)
      match st {
        Running => Running
        Failure => {
          self.repeat_done[idx] = 0
          Failure
        }
        Success => {
          self.repeat_done[idx] = self.repeat_done[idx] + 1
          if self.repeat_done[idx] >= max_reps {
            self.repeat_done[idx] = 0
            Success
          } else {
            Running
          }
        }
      }
    }
    ReactiveSequence => {
      let n = node.child_starts.length()
      for i = 0; i < n; i = i + 1 {
        let cidx = node.child_starts[i]
        let st = self.eval_node(cidx, bb, eval_cond, exec_action)
        if st != Success {
          // Halt any subsequent children that might have been running earlier
          for j = i + 1; j < n; j = j + 1 {
            self.halt_subtree(node.child_starts[j])
          }
          return st
        }
      }
      Success
    }
    MemSequence => {
      let n = node.child_starts.length()
      let start = self.mem_child[idx]
      for i = start; i < n; i = i + 1 {
        let cidx = node.child_starts[i]
        let st = self.eval_node(cidx, bb, eval_cond, exec_action)
        match st {
          Running => {
            self.mem_child[idx] = i
            return Running
          }
          Failure => {
            self.mem_child[idx] = 0
            return Failure
          }
          Success => ()
        }
      }
      self.mem_child[idx] = 0
      Success
    }
    ReactiveSelector => {
      let n = node.child_starts.length()
      for i = 0; i < n; i = i + 1 {
        let cidx = node.child_starts[i]
        let st = self.eval_node(cidx, bb, eval_cond, exec_action)
        if st != Failure {
          for j = i + 1; j < n; j = j + 1 {
            self.halt_subtree(node.child_starts[j])
          }
          return st
        }
      }
      Failure
    }
    Parallel(req_s, req_f) => {
      let n = node.child_starts.length()
      let mut succ = 0
      let mut fail = 0
      for i = 0; i < n; i = i + 1 {
        let st = self.eval_node(node.child_starts[i], bb, eval_cond, exec_action)
        match st {
          Success => succ = succ + 1
          Failure => fail = fail + 1
          Running => ()
        }
      }
      if succ >= req_s {
        self.halt_subtree(idx)
        Success
      } else if fail >= req_f {
        self.halt_subtree(idx)
        Failure
      } else {
        Running
      }
    }
  }
}

///|
/// Builder helper that compiles nested node specs into a flat pre-order array.
pub enum BtSpec {
  SpecComposite(NodeKind, Array[BtSpec])
  SpecLeaf(NodeKind)
}

///|
fn compile_rec(spec : BtSpec, out : Array[BtNode]) -> Int {
  let my_idx = out.length()
  match spec {
    SpecLeaf(kind) => {
      out.push({ kind, child_starts: [], end_idx: my_idx + 1 })
      my_idx
    }
    SpecComposite(kind, children) => {
      let child_starts : Array[Int] = []
      out.push({ kind, child_starts, end_idx: my_idx + 1 })
      for i = 0; i < children.length(); i = i + 1 {
        let c = compile_rec(children[i], out)
        child_starts.push(c)
      }
      let end_i = out.length()
      out[my_idx] = { kind, child_starts, end_idx: end_i }
      my_idx
    }
  }
}

///|
pub fn compile_tree(root : BtSpec) -> Array[BtNode] {
  let out : Array[BtNode] = []
  let _ = compile_rec(root, out)
  out
}
