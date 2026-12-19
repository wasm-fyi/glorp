/// Cooperative-preemptive reduction-counted BEAM actor scheduler with
/// Wasm 3.0 exception unwinding, links, monitors, and selective-receive wakeup.

pub suberror BeamExc {
  BeamExc(String, BeamTerm)
}

pub const REDUCTION_BUDGET : Int = 35

pub enum ProcStatus {
  PRunnable
  PWaiting(Int, Int) // (wake_tick: -1 if infinite, after_pc)
  PExited
}

pub struct SavedFrame {
  y_base : Int
  y_count : Int
  cp_fn : Int
  cp_pc : Int
}

pub struct EhFrame {
  catch_pc : Int
  frame_depth : Int
  y_len : Int
  y_base : Int
  fn_id : Int
  cp_fn : Int
  cp_pc : Int
}

pub struct BeamProcess {
  pid : Int
  mut status : ProcStatus
  x_regs : Array[BeamTerm]
  y_stack : Array[BeamTerm]
  mut y_base : Int
  frames : Array[SavedFrame]
  eh_stack : Array[EhFrame]
  mut cur_fn : Int
  mut pc : Int
  mut cp_fn : Int
  mut cp_pc : Int
  mailbox : Mailbox
  links : Array[Int]
  monitors_out : Array[(Int64, Int)] // (ref_id, target_pid)
  monitored_by : Array[(Int64, Int)] // (ref_id, watcher_pid)
  mut trap_exit : Bool
  mut last_exc_class : BeamTerm
  mut last_exc_reason : BeamTerm
  mut reductions : Int64
  mut preemptions : Int
  mut max_frame_depth : Int
}

pub struct BeamScheduler {
  beam_mod : BeamModule
  procs : Array[BeamProcess]
  run_queue : @deque.Deque[Int]
  waiting_pids : Array[Int]
  results : Map[String, BeamTerm]
  mut next_ref : Int64
  mut sched_tick : Int
  mut total_reductions : Int64
  mut total_preemptions : Int
  mut tail_calls : Int
  mut regular_calls : Int
  mut messages_sent : Int
  mut selective_skips : Int
  mut spawns : Int
  mut exceptions_raised : Int
  mut exceptions_caught : Int
  mut exit_signals_delivered : Int
  mut down_signals_delivered : Int
  mut timeouts_fired : Int
  mut max_frame_depth_overall : Int
}

pub fn BeamScheduler::new(beam_mod : BeamModule) -> BeamScheduler {
  {
    beam_mod,
    procs: [],
    run_queue: @deque.from_array([]),
    waiting_pids: [],
    results: Map::from_array([]),
    next_ref: 1000L,
    sched_tick: 0,
    total_reductions: 0L,
    total_preemptions: 0,
    tail_calls: 0,
    regular_calls: 0,
    messages_sent: 0,
    selective_skips: 0,
    spawns: 0,
    exceptions_raised: 0,
    exceptions_caught: 0,
    exit_signals_delivered: 0,
    down_signals_delivered: 0,
    timeouts_fired: 0,
    max_frame_depth_overall: 0,
  }
}

pub fn BeamScheduler::spawn_proc(
  self : BeamScheduler,
  fn_id : Int,
  args : Array[BeamTerm],
) -> Int {
  let pid = self.procs.length()
  let x_regs : Array[BeamTerm] = Array::make(16, TAtom("undefined"))
  for i = 0; i < args.length(); i = i + 1 {
    x_regs[i] = args[i]
  }
  let proc : BeamProcess = {
    pid,
    status: PRunnable,
    x_regs,
    y_stack: [],
    y_base: 0,
    frames: [],
    eh_stack: [],
    cur_fn: fn_id,
    pc: 0,
    cp_fn: -1,
    cp_pc: 0,
    mailbox: Mailbox::new(),
    links: [],
    monitors_out: [],
    monitored_by: [],
    trap_exit: false,
    last_exc_class: TAtom("none"),
    last_exc_reason: TAtom("none"),
    reductions: 0L,
    preemptions: 0,
    max_frame_depth: 0,
  }
  self.procs.push(proc)
  self.run_queue.push_back(pid)
  self.spawns = self.spawns + 1
  pid
}

fn read_reg(proc : BeamProcess, r : Reg) -> BeamTerm {
  match r {
    X(i) => proc.x_regs[i]
    Y(i) => proc.y_stack[proc.y_base + i]
  }
}

fn write_reg(proc : BeamProcess, r : Reg, v : BeamTerm) -> Unit {
  match r {
    X(i) => proc.x_regs[i] = v
    Y(i) => proc.y_stack[proc.y_base + i] = v
  }
}

fn eval_src(proc : BeamProcess, s : Src) -> BeamTerm {
  match s {
    SReg(r) => read_reg(proc, r)
    SLit(t) => t
  }
}

fn push_unique(arr : Array[Int], v : Int) -> Unit {
  for i = 0; i < arr.length(); i = i + 1 {
    if arr[i] == v {
      return
    }
  }
  arr.push(v)
}

fn remove_pid_from(arr : Array[Int], v : Int) -> Unit {
  let mut i = 0
  while i < arr.length() {
    if arr[i] == v {
      let _ = arr.remove(i)
    } else {
      i = i + 1
    }
  }
}

fn BeamScheduler::deliver_message(
  self : BeamScheduler,
  target_pid : Int,
  msg : BeamTerm,
) -> Unit {
  if target_pid < 0 || target_pid >= self.procs.length() {
    return
  }
  let target = self.procs[target_pid]
  match target.status {
    PExited => ()
    PRunnable => {
      target.mailbox.enqueue(msg)
      self.messages_sent = self.messages_sent + 1
    }
    PWaiting(_, _) => {
      target.mailbox.enqueue(msg)
      self.messages_sent = self.messages_sent + 1
      target.status = PRunnable
      remove_pid_from(self.waiting_pids, target_pid)
      self.run_queue.push_back(target_pid)
    }
  }
}

fn BeamScheduler::terminate_process(
  self : BeamScheduler,
  pid : Int,
  reason : BeamTerm,
) -> Unit {
  let proc = self.procs[pid]
  match proc.status {
    PExited => return
    _ => ()
  }
  proc.status = PExited
  remove_pid_from(self.waiting_pids, pid)
  if proc.max_frame_depth > self.max_frame_depth_overall {
    self.max_frame_depth_overall = proc.max_frame_depth
  }

  let is_normal = term_eq(reason, TAtom("normal"))

  // Notify monitored_by watchers with {'DOWN', Ref, process, Pid, Reason}
  let watchers = proc.monitored_by.copy()
  proc.monitored_by.clear()
  for i = 0; i < watchers.length(); i = i + 1 {
    let (ref_id, watcher_pid) = watchers[i]
    let down_msg = TTuple([
      TAtom("DOWN"),
      TRef(ref_id),
      TAtom("process"),
      TPid(pid),
      reason,
    ])
    self.down_signals_delivered = self.down_signals_delivered + 1
    self.deliver_message(watcher_pid, down_msg)
  }

  // Notify linked processes
  let linked = proc.links.copy()
  proc.links.clear()
  for i = 0; i < linked.length(); i = i + 1 {
    let other_pid = linked[i]
    if other_pid >= 0 && other_pid < self.procs.length() {
      let other = self.procs[other_pid]
      remove_pid_from(other.links, pid)
      match other.status {
        PExited => ()
        _ =>
          if other.trap_exit {
            let exit_msg = TTuple([TAtom("EXIT"), TPid(pid), reason])
            self.exit_signals_delivered = self.exit_signals_delivered + 1
            self.deliver_message(other_pid, exit_msg)
          } else if !is_normal {
            self.exit_signals_delivered = self.exit_signals_delivered + 1
            self.terminate_process(other_pid, reason)
          }
      }
    }
  }
}

fn eval_binop(op : BinOp, lv : BeamTerm, rv : BeamTerm) -> BeamTerm raise BeamExc {
  match op {
    OpEq => TAtom(if term_eq(lv, rv) { "true" } else { "false" })
    _ => {
      let a = match term_to_i64(lv) {
        Some(v) => v
        None => raise BeamExc("error", TAtom("badarith"))
      }
      let b = match term_to_i64(rv) {
        Some(v) => v
        None => raise BeamExc("error", TAtom("badarith"))
      }
      match op {
        OpAdd => make_int_term(a + b)
        OpSub => make_int_term(a - b)
        OpMul => make_int_term(a * b)
        OpDiv => {
          if b == 0L {
            raise BeamExc("error", TAtom("badarith"))
          }
          make_int_term(a / b)
        }
        OpRem => {
          if b == 0L {
            raise BeamExc("error", TAtom("badarith"))
          }
          make_int_term(a % b)
        }
        OpBand => make_int_term(a & b)
        OpBxor => make_int_term(a ^ b)
        OpLt => TAtom(if a < b { "true" } else { "false" })
        OpLe => TAtom(if a <= b { "true" } else { "false" })
        OpGt => TAtom(if a > b { "true" } else { "false" })
        _ => TAtom("false")
      }
    }
  }
}

fn BeamScheduler::step_instr(
  self : BeamScheduler,
  proc : BeamProcess,
) -> Int raise BeamExc {
  let code = self.beam_mod.functions[proc.cur_fn].code
  let instr = code[proc.pc]
  let mut cost = 1

  match instr {
    Move(dst, src) => {
      write_reg(proc, dst, eval_src(proc, src))
      proc.pc = proc.pc + 1
    }
    Bin(dst, op, ls, rs) => {
      let res = eval_binop(op, eval_src(proc, ls), eval_src(proc, rs))
      write_reg(proc, dst, res)
      proc.pc = proc.pc + 1
    }
    IsType(dst, ty, src) => {
      let v = eval_src(proc, src)
      let ok = match ty {
        "int" =>
          match v {
            TSmallInt(_) | TBigInt(_) => true
            _ => false
          }
        "atom" =>
          match v {
            TAtom(_) => true
            _ => false
          }
        "tuple" =>
          match v {
            TTuple(_) => true
            _ => false
          }
        "list" =>
          match v {
            TNil | TCons(_, _) => true
            _ => false
          }
        "pid" =>
          match v {
            TPid(_) => true
            _ => false
          }
        "map" =>
          match v {
            TMap(_) => true
            _ => false
          }
        _ => false
      }
      write_reg(proc, dst, TAtom(if ok { "true" } else { "false" }))
      proc.pc = proc.pc + 1
    }
    PutTuple(dst, elems) => {
      let arr : Array[BeamTerm] = []
      for i = 0; i < elems.length(); i = i + 1 {
        arr.push(eval_src(proc, elems[i]))
      }
      write_reg(proc, dst, TTuple(arr))
      proc.pc = proc.pc + 1
    }
    PutList(dst, hs, ts) => {
      write_reg(proc, dst, TCons(eval_src(proc, hs), eval_src(proc, ts)))
      proc.pc = proc.pc + 1
    }
    PutMap(dst, pairs) => {
      let mut m = TMap([])
      for i = 0; i < pairs.length(); i = i + 1 {
        let (ks, vs) = pairs[i]
        let kv = eval_src(proc, ks)
        let vv = eval_src(proc, vs)
        match m {
          TMap(arr) => m = map_put_entry(arr, kv, vv)
          _ => ()
        }
      }
      write_reg(proc, dst, m)
      proc.pc = proc.pc + 1
    }
    MapPut(dst, ms, ks, vs) => {
      match eval_src(proc, ms) {
        TMap(arr) => {
          write_reg(proc, dst, map_put_entry(arr, eval_src(proc, ks), eval_src(proc, vs)))
          proc.pc = proc.pc + 1
        }
        _ => raise BeamExc("error", TAtom("badmap"))
      }
    }
    MapGet(dst, ms, ks, fail_pc) => {
      match eval_src(proc, ms) {
        TMap(arr) =>
          match map_lookup(arr, eval_src(proc, ks)) {
            Some(v) => {
              write_reg(proc, dst, v)
              proc.pc = proc.pc + 1
            }
            None => proc.pc = fail_pc
          }
        _ => raise BeamExc("error", TAtom("badmap"))
      }
    }
    GetTupleElem(dst, ts, idx) => {
      match eval_src(proc, ts) {
        TTuple(arr) => {
          if idx < 0 || idx >= arr.length() {
            raise BeamExc("error", TAtom("badarg"))
          }
          write_reg(proc, dst, arr[idx])
          proc.pc = proc.pc + 1
        }
        _ => raise BeamExc("error", TAtom("badarg"))
      }
    }
    Match(src, pat, fail_pc) => {
      let binds : Array[(Reg, BeamTerm)] = []
      if match_pattern(pat, eval_src(proc, src), binds) {
        for i = 0; i < binds.length(); i = i + 1 {
          let (r, v) = binds[i]
          write_reg(proc, r, v)
        }
        proc.pc = proc.pc + 1
      } else {
        proc.pc = fail_pc
      }
    }
    Jump(target) => proc.pc = target
    JumpIfAtom(src, atom, target) => {
      match eval_src(proc, src) {
        TAtom(a) => if a == atom { proc.pc = target } else { proc.pc = proc.pc + 1 }
        _ => proc.pc = proc.pc + 1
      }
    }
    JumpIfNotTrue(src, target) => {
      match eval_src(proc, src) {
        TAtom(a) => if a == "true" { proc.pc = proc.pc + 1 } else { proc.pc = target }
        _ => proc.pc = target
      }
    }
    Allocate(n) => {
      proc.frames.push({
        y_base: proc.y_base,
        y_count: n,
        cp_fn: proc.cp_fn,
        cp_pc: proc.cp_pc,
      })
      proc.y_base = proc.y_stack.length()
      for i = 0; i < n; i = i + 1 {
        proc.y_stack.push(TAtom("undefined"))
      }
      if proc.frames.length() > proc.max_frame_depth {
        proc.max_frame_depth = proc.frames.length()
      }
      proc.pc = proc.pc + 1
    }
    Deallocate(n) => {
      for i = 0; i < n; i = i + 1 {
        let _ = proc.y_stack.pop()
      }
      let frame = proc.frames.pop().unwrap()
      proc.y_base = frame.y_base
      proc.cp_fn = frame.cp_fn
      proc.cp_pc = frame.cp_pc
      proc.pc = proc.pc + 1
    }
    Call(fn_id, _arity) => {
      proc.cp_fn = proc.cur_fn
      proc.cp_pc = proc.pc + 1
      proc.cur_fn = fn_id
      proc.pc = 0
      self.regular_calls = self.regular_calls + 1
      cost = 2
    }
    CallOnly(fn_id, _arity) => {
      proc.cur_fn = fn_id
      proc.pc = 0
      self.tail_calls = self.tail_calls + 1
      cost = 2
    }
    CallLast(fn_id, _arity, n) => {
      for i = 0; i < n; i = i + 1 {
        let _ = proc.y_stack.pop()
      }
      let frame = proc.frames.pop().unwrap()
      proc.y_base = frame.y_base
      proc.cp_fn = frame.cp_fn
      proc.cp_pc = frame.cp_pc
      proc.cur_fn = fn_id
      proc.pc = 0
      self.tail_calls = self.tail_calls + 1
      cost = 2
    }
    Ret => {
      if proc.cp_fn < 0 {
        self.terminate_process(proc.pid, TAtom("normal"))
      } else {
        proc.cur_fn = proc.cp_fn
        proc.pc = proc.cp_pc
        proc.cp_fn = -1
        proc.cp_pc = 0
      }
    }
    LoopRec(empty_pc) => {
      match proc.mailbox.peek_current() {
        Some(msg) => {
          proc.x_regs[0] = msg
          proc.pc = proc.pc + 1
        }
        None => proc.pc = empty_pc
      }
    }
    LoopRecEnd(loop_pc) => {
      proc.mailbox.advance_skip()
      self.selective_skips = self.selective_skips + 1
      proc.pc = loop_pc
    }
    RemoveMessage => {
      let _ = proc.mailbox.remove_current()
      proc.pc = proc.pc + 1
    }
    Wait(loop_pc) => {
      proc.status = PWaiting(-1, loop_pc)
      proc.pc = loop_pc
      push_unique(self.waiting_pids, proc.pid)
    }
    WaitTimeout(ticks, loop_pc, after_pc) => {
      if ticks <= 0 {
        proc.mailbox.reset_cursor()
        proc.pc = after_pc
        self.timeouts_fired = self.timeouts_fired + 1
      } else {
        proc.status = PWaiting(self.sched_tick + ticks, after_pc)
        proc.pc = loop_pc
        push_unique(self.waiting_pids, proc.pid)
      }
    }
    SelfPid(dst) => {
      write_reg(proc, dst, TPid(proc.pid))
      proc.pc = proc.pc + 1
    }
    MakeRef(dst) => {
      let r = self.next_ref
      self.next_ref = r + 1L
      write_reg(proc, dst, TRef(r))
      proc.pc = proc.pc + 1
    }
    Send(pid_src, msg_src) => {
      let msg = eval_src(proc, msg_src)
      match eval_src(proc, pid_src) {
        TPid(tpid) => self.deliver_message(tpid, msg)
        _ => raise BeamExc("error", TAtom("badarg"))
      }
      proc.pc = proc.pc + 1
      cost = 2
    }
    Spawn(dst, fn_id, arg_srcs) => {
      let args : Array[BeamTerm] = []
      for i = 0; i < arg_srcs.length(); i = i + 1 {
        args.push(eval_src(proc, arg_srcs[i]))
      }
      let child_pid = self.spawn_proc(fn_id, args)
      write_reg(proc, dst, TPid(child_pid))
      proc.pc = proc.pc + 1
      cost = 2
    }
    SpawnLink(dst, fn_id, arg_srcs) => {
      let args : Array[BeamTerm] = []
      for i = 0; i < arg_srcs.length(); i = i + 1 {
        args.push(eval_src(proc, arg_srcs[i]))
      }
      let child_pid = self.spawn_proc(fn_id, args)
      push_unique(proc.links, child_pid)
      push_unique(self.procs[child_pid].links, proc.pid)
      write_reg(proc, dst, TPid(child_pid))
      proc.pc = proc.pc + 1
      cost = 2
    }
    Monitor(dst, pid_src) => {
      let r = self.next_ref
      self.next_ref = r + 1L
      match eval_src(proc, pid_src) {
        TPid(tpid) =>
          if tpid >= 0 && tpid < self.procs.length() {
            let target = self.procs[tpid]
            match target.status {
              PExited => {
                let down_msg = TTuple([
                  TAtom("DOWN"),
                  TRef(r),
                  TAtom("process"),
                  TPid(tpid),
                  TAtom("noproc"),
                ])
                self.down_signals_delivered = self.down_signals_delivered + 1
                self.deliver_message(proc.pid, down_msg)
              }
              _ => {
                proc.monitors_out.push((r, tpid))
                target.monitored_by.push((r, proc.pid))
              }
            }
          }
        _ => raise BeamExc("error", TAtom("badarg"))
      }
      write_reg(proc, dst, TRef(r))
      proc.pc = proc.pc + 1
    }
    Demonitor(ref_src) => {
      match eval_src(proc, ref_src) {
        TRef(rid) => {
          let mut i = 0
          while i < proc.monitors_out.length() {
            let (r, tpid) = proc.monitors_out[i]
            if r == rid {
              let _ = proc.monitors_out.remove(i)
              if tpid >= 0 && tpid < self.procs.length() {
                let target = self.procs[tpid]
                let mut j = 0
                while j < target.monitored_by.length() {
                  let (mr, _) = target.monitored_by[j]
                  if mr == rid {
                    let _ = target.monitored_by.remove(j)
                  } else {
                    j = j + 1
                  }
                }
              }
            } else {
              i = i + 1
            }
          }
        }
        _ => ()
      }
      proc.pc = proc.pc + 1
    }
    TrapExit(flag_src) => {
      proc.trap_exit = term_eq(eval_src(proc, flag_src), TAtom("true"))
      proc.pc = proc.pc + 1
    }
    TryCatch(catch_pc) => {
      proc.eh_stack.push({
        catch_pc,
        frame_depth: proc.frames.length(),
        y_len: proc.y_stack.length(),
        y_base: proc.y_base,
        fn_id: proc.cur_fn,
        cp_fn: proc.cp_fn,
        cp_pc: proc.cp_pc,
      })
      proc.pc = proc.pc + 1
    }
    TryEnd => {
      let _ = proc.eh_stack.pop()
      proc.pc = proc.pc + 1
    }
    Raise(cls, reason_src) => {
      raise BeamExc(cls, eval_src(proc, reason_src))
    }
    GetException(dst_cls, dst_reason) => {
      write_reg(proc, dst_cls, proc.last_exc_class)
      write_reg(proc, dst_reason, proc.last_exc_reason)
      proc.pc = proc.pc + 1
    }
    EmitResult(key, val_src) => {
      self.results.set(key, eval_src(proc, val_src))
      proc.pc = proc.pc + 1
    }
  }
  cost
}

fn BeamScheduler::run_timeslice(self : BeamScheduler, pid : Int) -> Unit {
  let proc = self.procs[pid]
  let mut rem = REDUCTION_BUDGET

  while rem > 0 {
    match proc.status {
      PRunnable => ()
      _ => return
    }
    let mut cost = 1
    try {
      cost = self.step_instr(proc)
    } catch {
      BeamExc(cls, reason) => {
        self.exceptions_raised = self.exceptions_raised + 1
        match proc.eh_stack.pop() {
          Some(eh) => {
            while proc.frames.length() > eh.frame_depth {
              let _ = proc.frames.pop()
            }
            while proc.y_stack.length() > eh.y_len {
              let _ = proc.y_stack.pop()
            }
            proc.y_base = eh.y_base
            proc.cur_fn = eh.fn_id
            proc.cp_fn = eh.cp_fn
            proc.cp_pc = eh.cp_pc
            proc.pc = eh.catch_pc
            proc.last_exc_class = TAtom(cls)
            proc.last_exc_reason = reason
            self.exceptions_caught = self.exceptions_caught + 1
          }
          None => {
            let exit_reason = if cls == "exit" {
              reason
            } else {
              TTuple([TAtom(cls), reason])
            }
            self.terminate_process(pid, exit_reason)
            return
          }
        }
      }
    }
    proc.reductions = proc.reductions + cost.to_int64()
    self.total_reductions = self.total_reductions + cost.to_int64()
    rem = rem - cost
  }

  match proc.status {
    PRunnable => {
      proc.preemptions = proc.preemptions + 1
      self.total_preemptions = self.total_preemptions + 1
      self.run_queue.push_back(pid)
    }
    _ => ()
  }
}

fn BeamScheduler::check_timeouts(self : BeamScheduler) -> Unit {
  let mut i = 0
  while i < self.waiting_pids.length() {
    let pid = self.waiting_pids[i]
    let proc = self.procs[pid]
    match proc.status {
      PWaiting(wake_tick, after_pc) =>
        if wake_tick >= 0 && self.sched_tick >= wake_tick {
          let _ = self.waiting_pids.remove(i)
          proc.mailbox.reset_cursor()
          proc.pc = after_pc
          proc.status = PRunnable
          self.timeouts_fired = self.timeouts_fired + 1
          self.run_queue.push_back(pid)
          continue
        }
      _ => ()
    }
    i = i + 1
  }
}

pub fn BeamScheduler::run_until_idle(self : BeamScheduler, max_slices : Int) -> Unit {
  let mut slices = 0
  while slices < max_slices {
    match self.run_queue.pop_front() {
      Some(pid) => {
        self.run_timeslice(pid)
        slices = slices + 1
        // Advance scheduler tick periodically and check WaitTimeout expirations
        if slices % 3 == 0 || self.run_queue.is_empty() {
          self.sched_tick = self.sched_tick + 1
          self.check_timeouts()
        }
      }
      None => {
        if self.waiting_pids.length() == 0 {
          break
        }
        // Check if any waiting process has a finite timeout
        let mut has_timeout = false
        for i = 0; i < self.waiting_pids.length(); i = i + 1 {
          let p = self.procs[self.waiting_pids[i]]
          match p.status {
            PWaiting(wt, _) => if wt >= 0 { has_timeout = true }
            _ => ()
          }
        }
        if !has_timeout {
          break
        }
        self.sched_tick = self.sched_tick + 1
        self.check_timeouts()
        slices = slices + 1
      }
    }
  }
}
