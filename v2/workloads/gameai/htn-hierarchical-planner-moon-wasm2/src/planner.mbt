///|
pub(all) struct PlanStep {
  op_id : Int
  arg0 : Int
  arg1 : Int
  cost : Int
}

///|
pub(all) struct PlanResult {
  success : Bool
  steps : Array[PlanStep]
  total_cost : Int
  backtracks : Int
  expansions : Int
  final_state : WorldState
}

///|
priv struct BacktrackFrame {
  saved_state : WorldState
  saved_tasks : Array[Task]
  saved_plan_len : Int
  saved_cost : Int
  candidates : Array[MethodDef]
  mut next_idx : Int
}

///|
fn find_shortest_path(
  adj : Array[Array[Int]],
  start : Int,
  goal : Int,
) -> Array[Int] {
  if start == goal {
    return []
  }
  let n = adj.length()
  let prev = FixedArray::make(n, -1)
  let visited = FixedArray::make(n, false)
  let q : @deque.Deque[Int] = @deque.new()
  visited[start] = true
  q.push_back(start)
  let mut found = false
  while not(q.is_empty()) {
    match q.pop_front() {
      None => break
      Some(u) => {
        if u == goal {
          found = true
          break
        }
        let nbrs = adj[u]
        for i = 0; i < nbrs.length(); i = i + 1 {
          let v = nbrs[i]
          if not(visited[v]) {
            visited[v] = true
            prev[v] = u
            q.push_back(v)
          }
        }
      }
    }
  }
  if not(found) {
    return []
  }
  let rev : Array[Int] = []
  let mut cur = goal
  while cur != start && cur >= 0 {
    rev.push(cur)
    cur = prev[cur]
  }
  let path : Array[Int] = []
  for i = rev.length() - 1; i >= 0; i = i - 1 {
    path.push(rev[i])
  }
  path
}

///|
fn apply_operator(
  state : WorldState,
  op : OperatorDef,
  arg0 : Int,
) -> Bool {
  if not(state.has_facts(op.req_facts)) {
    return false
  }
  if not(state.lacks_facts(op.forbid_facts)) {
    return false
  }
  if op.req_loc >= 0 && state.agent_loc != op.req_loc {
    return false
  }
  if op.res_idx >= 0 && state.resources[op.res_idx] < op.res_cost {
    return false
  }
  if op.res2_idx >= 0 && state.resources[op.res2_idx] < op.res2_cost {
    return false
  }
  if op.res_idx >= 0 {
    state.resources[op.res_idx] -= op.res_cost
  }
  if op.res2_idx >= 0 {
    state.resources[op.res2_idx] -= op.res2_cost
  }
  if op.gain_idx >= 0 {
    state.resources[op.gain_idx] += op.gain_amt
  }
  state.facts = (state.facts & op.del_facts.lnot()) | op.add_facts
  if op.id == op_move {
    state.agent_loc = arg0
  } else if op.move_to >= 0 {
    state.agent_loc = op.move_to
  }
  if op.threat_zone >= 0 && op.threat_zone < 12 {
    let nt = state.zone_threat[op.threat_zone] + op.threat_delta
    state.zone_threat[op.threat_zone] = if nt < 0 { 0 } else { nt }
  }
  state.step_count += 1
  true
}

///|
fn method_applicable(state : WorldState, m : MethodDef) -> Bool {
  if not(state.has_facts(m.req_facts)) {
    return false
  }
  if not(state.lacks_facts(m.forbid_facts)) {
    return false
  }
  if m.req_res_idx >= 0 && state.resources[m.req_res_idx] < m.req_res_min {
    return false
  }
  if m.max_threat_zone >= 0 &&
    state.zone_threat[m.max_threat_zone] > m.max_threat_val {
    return false
  }
  true
}

///|
fn clone_tasks(tasks : Array[Task]) -> Array[Task] {
  let out : Array[Task] = []
  for i = 0; i < tasks.length(); i = i + 1 {
    out.push(tasks[i])
  }
  out
}

///|
pub fn HtnLibrary::plan(
  self : HtnLibrary,
  init_state : WorldState,
  initial_tasks : Array[Task],
  max_iters~ : Int = 2048,
) -> PlanResult {
  let mut state = init_state.clone()
  // Task stack stored with top of stack at the end of `task_stack`
  let mut task_stack : Array[Task] = []
  for i = initial_tasks.length() - 1; i >= 0; i = i - 1 {
    task_stack.push(initial_tasks[i])
  }
  let plan : Array[PlanStep] = []
  let mut total_cost = 0
  let bt_stack : Array[BacktrackFrame] = []
  let mut backtracks = 0
  let mut expansions = 0
  let mut iters = 0

  while iters < max_iters {
    iters += 1
    if task_stack.is_empty() {
      return {
        success: true,
        steps: plan,
        total_cost,
        backtracks,
        expansions,
        final_state: state,
      }
    }

    let top = task_stack.pop().unwrap()
    let mut need_backtrack = false

    match top {
      Task::Primitive(op_id, arg0, arg1) => {
        match self.ops.get(op_id) {
          None => need_backtrack = true
          Some(op) => {
            if apply_operator(state, op, arg0) {
              plan.push({ op_id, arg0, arg1, cost: op.cost })
              total_cost += op.cost
            } else {
              need_backtrack = true
            }
          }
        }
      }
      Task::Compound(cid, arg0, _arg1) => {
        expansions += 1
        if cid == ct_navigate_to {
          let path = find_shortest_path(self.adj, state.agent_loc, arg0)
          for i = path.length() - 1; i >= 0; i = i - 1 {
            task_stack.push(Task::Primitive(op_move, path[i], 0))
          }
        } else {
          let candidates : Array[MethodDef] = []
          match self.methods.get(cid) {
            None => ()
            Some(ms) => {
              for i = 0; i < ms.length(); i = i + 1 {
                if method_applicable(state, ms[i]) {
                  candidates.push(ms[i])
                }
              }
            }
          }
          if candidates.is_empty() {
            need_backtrack = true
          } else {
            // Save backtrack frame with remaining stack before expanding candidate 0
            if candidates.length() > 1 {
              bt_stack.push({
                saved_state: state.clone(),
                saved_tasks: clone_tasks(task_stack),
                saved_plan_len: plan.length(),
                saved_cost: total_cost,
                candidates,
                next_idx: 1,
              })
            }
            let chosen = candidates[0]
            for i = chosen.subtasks.length() - 1; i >= 0; i = i - 1 {
              task_stack.push(chosen.subtasks[i])
            }
          }
        }
      }
    }

    if need_backtrack {
      backtracks += 1
      let mut resumed = false
      while not(bt_stack.is_empty()) {
        let frame = bt_stack[bt_stack.length() - 1]
        if frame.next_idx < frame.candidates.length() {
          let m = frame.candidates[frame.next_idx]
          frame.next_idx += 1
          state = frame.saved_state.clone()
          task_stack = clone_tasks(frame.saved_tasks)
          while plan.length() > frame.saved_plan_len {
            let _ = plan.pop()
          }
          total_cost = frame.saved_cost
          for i = m.subtasks.length() - 1; i >= 0; i = i - 1 {
            task_stack.push(m.subtasks[i])
          }
          if frame.next_idx >= frame.candidates.length() {
            let _ = bt_stack.pop()
          }
          resumed = true
          break
        } else {
          let _ = bt_stack.pop()
        }
      }
      if not(resumed) {
        return {
          success: false,
          steps: plan,
          total_cost,
          backtracks,
          expansions,
          final_state: state,
        }
      }
    }
  }

  {
    success: false,
    steps: plan,
    total_cost,
    backtracks,
    expansions,
    final_state: state,
  }
}
