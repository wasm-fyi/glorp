// Courcoubetis Nested-DFS LTL/Buchi checker + CTL fixed-point evaluator

priv struct NdfsResult {
  holds : Bool // true iff NO accepting cycle exists in product with negated property
  blue_visited : Int
  red_visited : Int
  lasso_stem_len : Int
  lasso_cycle_len : Int
  lasso_verified : Bool
}

fn ap_matches(ap_mask : Int, pos_mask : Int, neg_mask : Int) -> Bool {
  (ap_mask & pos_mask) == pos_mask && (ap_mask & neg_mask) == 0
}

priv struct DfsFrame {
  pid : Int
  mut ki : Int
  mut bi : Int
}

fn verify_lasso(
  model : KripkeModel,
  buchi : BuchiAuto,
  stem : Array[Int],
  cycle : Array[Int],
) -> Bool {
  if cycle.length() == 0 {
    return false
  }
  let b_n = buchi.num_states
  // Check start is valid initial product state
  let p0 = if stem.length() > 0 { stem[0] } else { cycle[0] }
  let k0 = p0 / b_n
  let q0 = p0 % b_n
  if !model.init_states.contains(k0) || !buchi.init_states.contains(q0) {
    return false
  }
  if !ap_matches(model.ap_masks[k0], buchi.pos_mask[q0], buchi.neg_mask[q0]) {
    return false
  }

  // Verify full path transitions stem ++ cycle
  let full : Array[Int] = []
  for i = 0; i < stem.length(); i = i + 1 {
    full.push(stem[i])
  }
  for i = 0; i < cycle.length(); i = i + 1 {
    full.push(cycle[i])
  }
  for i = 0; i + 1 < full.length(); i = i + 1 {
    let u = full[i]
    let v = full[i + 1]
    let ku = u / b_n
    let qu = u % b_n
    let kv = v / b_n
    let qv = v % b_n
    if !model.adj[ku].contains(kv) || !buchi.trans[qu].contains(qv) {
      return false
    }
    if !ap_matches(model.ap_masks[kv], buchi.pos_mask[qv], buchi.neg_mask[qv]) {
      return false
    }
  }
  // Cycle must close back to cycle[0] and contain an accepting state
  let last = full[full.length() - 1]
  let c0 = cycle[0]
  let kl = last / b_n
  let ql = last % b_n
  let kc = c0 / b_n
  let qc = c0 % b_n
  if !model.adj[kl].contains(kc) || !buchi.trans[ql].contains(qc) {
    return false
  }
  let mut has_acc = false
  for i = 0; i < cycle.length(); i = i + 1 {
    let q = cycle[i] % b_n
    if buchi.is_accepting[q] {
      has_acc = true
    }
  }
  has_acc
}

fn check_ltl_ndfs(model : KripkeModel, prop_ltl : Ltl) -> NdfsResult {
  // Negate property to search for counterexample lasso in M x B(!phi)
  let neg_prop = LNot(prop_ltl)
  let buchi = ltl_to_nba(neg_prop)
  let b_n = buchi.num_states
  if b_n == 0 || buchi.init_states.length() == 0 {
    return {
      holds: true,
      blue_visited: 0,
      red_visited: 0,
      lasso_stem_len: 0,
      lasso_cycle_len: 0,
      lasso_verified: true,
    }
  }

  let total_prod = model.num_states * b_n
  let blue = Array::make(total_prod, false)
  let red = Array::make(total_prod, false)
  let on_blue_stack = Array::make(total_prod, false)
  let mut blue_cnt = 0
  let mut red_cnt = 0

  let blue_stack : Array[DfsFrame] = []
  let blue_path : Array[Int] = []

  // Helper: iterative Red DFS from accepting product state `seed`
  let run_red = fn(seed : Int) -> (Bool, Array[Int], Int) {
    let red_stack : Array[DfsFrame] = [{ pid: seed, ki: 0, bi: 0 }]
    let red_path : Array[Int] = [seed]
    if !red[seed] {
      red[seed] = true
      red_cnt = red_cnt + 1
    }
    while red_stack.length() > 0 {
      let top_idx = red_stack.length() - 1
      let frame = red_stack[top_idx]
      let k = frame.pid / b_n
      let q = frame.pid % b_n
      let kadj = model.adj[k]
      let btrans = buchi.trans[q]

      let mut pushed = false
      while frame.ki < kadj.length() && !pushed {
        let k2 = kadj[frame.ki]
        let ap2 = model.ap_masks[k2]
        while frame.bi < btrans.length() && !pushed {
          let q2 = btrans[frame.bi]
          frame.bi = frame.bi + 1
          if ap_matches(ap2, buchi.pos_mask[q2], buchi.neg_mask[q2]) {
            let npid = k2 * b_n + q2
            if on_blue_stack[npid] {
              // Found accepting cycle closing at npid!
              return (true, red_path, npid)
            }
            if !red[npid] {
              red[npid] = true
              red_cnt = red_cnt + 1
              red_stack.push({ pid: npid, ki: 0, bi: 0 })
              red_path.push(npid)
              pushed = true
            }
          }
        }
        if !pushed {
          frame.bi = 0
          frame.ki = frame.ki + 1
        }
      }
      if !pushed {
        ignore(red_stack.pop())
        ignore(red_path.pop())
      }
    }
    (false, [], -1)
  }

  for ik = 0; ik < model.init_states.length(); ik = ik + 1 {
    let k0 = model.init_states[ik]
    let ap0 = model.ap_masks[k0]
    for ib = 0; ib < buchi.init_states.length(); ib = ib + 1 {
      let q0 = buchi.init_states[ib]
      if !ap_matches(ap0, buchi.pos_mask[q0], buchi.neg_mask[q0]) {
        continue
      }
      let p0 = k0 * b_n + q0
      if blue[p0] {
        continue
      }
      blue[p0] = true
      on_blue_stack[p0] = true
      blue_cnt = blue_cnt + 1
      blue_stack.push({ pid: p0, ki: 0, bi: 0 })
      blue_path.push(p0)

      while blue_stack.length() > 0 {
        let top_idx = blue_stack.length() - 1
        let frame = blue_stack[top_idx]
        let k = frame.pid / b_n
        let q = frame.pid % b_n
        let kadj = model.adj[k]
        let btrans = buchi.trans[q]

        let mut pushed = false
        while frame.ki < kadj.length() && !pushed {
          let k2 = kadj[frame.ki]
          let ap2 = model.ap_masks[k2]
          while frame.bi < btrans.length() && !pushed {
            let q2 = btrans[frame.bi]
            frame.bi = frame.bi + 1
            if ap_matches(ap2, buchi.pos_mask[q2], buchi.neg_mask[q2]) {
              let npid = k2 * b_n + q2
              if !blue[npid] {
                blue[npid] = true
                on_blue_stack[npid] = true
                blue_cnt = blue_cnt + 1
                blue_stack.push({ pid: npid, ki: 0, bi: 0 })
                blue_path.push(npid)
                pushed = true
              }
            }
          }
          if !pushed {
            frame.bi = 0
            frame.ki = frame.ki + 1
          }
        }

        if !pushed {
          // Post-order of blue DFS on frame.pid
          if buchi.is_accepting[q] {
            let (found, red_path, target_pid) = run_red(frame.pid)
            if found {
              // Build stem = blue_path[0..<split_idx], cycle = blue_path[split_idx..] + red_path[1..]
              let mut split_idx = 0
              for idx = 0; idx < blue_path.length(); idx = idx + 1 {
                if blue_path[idx] == target_pid {
                  split_idx = idx
                  break
                }
              }
              let stem : Array[Int] = []
              for idx = 0; idx < split_idx; idx = idx + 1 {
                stem.push(blue_path[idx])
              }
              let cycle : Array[Int] = []
              for idx = split_idx; idx < blue_path.length(); idx = idx + 1 {
                cycle.push(blue_path[idx])
              }
              for idx = 1; idx < red_path.length(); idx = idx + 1 {
                cycle.push(red_path[idx])
              }
              let ok = verify_lasso(model, buchi, stem, cycle)
              return {
                holds: false,
                blue_visited: blue_cnt,
                red_visited: red_cnt,
                lasso_stem_len: stem.length(),
                lasso_cycle_len: cycle.length(),
                lasso_verified: ok,
              }
            }
          }
          on_blue_stack[frame.pid] = false
          ignore(blue_stack.pop())
          ignore(blue_path.pop())
        }
      }
    }
  }

  {
    holds: true,
    blue_visited: blue_cnt,
    red_visited: red_cnt,
    lasso_stem_len: 0,
    lasso_cycle_len: 0,
    lasso_verified: true,
  }
}

// CTL fixed-point model checker over KripkeModel
priv enum Ctl {
  CTrue
  CFalse
  CProp(Int)
  CNot(Ctl)
  CAnd(Ctl, Ctl)
  COr(Ctl, Ctl)
  CEX(Ctl)
  CEU(Ctl, Ctl)
  CEG(Ctl)
  CAX(Ctl)
  CEF(Ctl)
  CAF(Ctl)
  CAG(Ctl)
  CAU(Ctl, Ctl)
}

fn ctl_eval(model : KripkeModel, rev_adj : Array[Array[Int]], f : Ctl) -> Array[Bool] {
  let n = model.num_states
  match f {
    CTrue => Array::make(n, true)
    CFalse => Array::make(n, false)
    CProp(p) => {
      let bit = 1 << p
      Array::makei(n, fn(s) { (model.ap_masks[s] & bit) != 0 })
    }
    CNot(a) => {
      let sa = ctl_eval(model, rev_adj, a)
      Array::makei(n, fn(s) { !sa[s] })
    }
    CAnd(a, b) => {
      let sa = ctl_eval(model, rev_adj, a)
      let sb = ctl_eval(model, rev_adj, b)
      Array::makei(n, fn(s) { sa[s] && sb[s] })
    }
    COr(a, b) => {
      let sa = ctl_eval(model, rev_adj, a)
      let sb = ctl_eval(model, rev_adj, b)
      Array::makei(n, fn(s) { sa[s] || sb[s] })
    }
    CEX(a) => {
      let sa = ctl_eval(model, rev_adj, a)
      let res = Array::make(n, false)
      for t = 0; t < n; t = t + 1 {
        if sa[t] {
          let preds = rev_adj[t]
          for i = 0; i < preds.length(); i = i + 1 {
            res[preds[i]] = true
          }
        }
      }
      res
    }
    CEU(a, b) => {
      let sa = ctl_eval(model, rev_adj, a)
      let sb = ctl_eval(model, rev_adj, b)
      let res = sb.copy()
      let q : @deque.Deque[Int] = @deque.Deque([])
      for s = 0; s < n; s = s + 1 {
        if res[s] {
          q.push_back(s)
        }
      }
      while !q.is_empty() {
        let t = q.pop_front().unwrap()
        let preds = rev_adj[t]
        for i = 0; i < preds.length(); i = i + 1 {
          let p = preds[i]
          if !res[p] && sa[p] {
            res[p] = true
            q.push_back(p)
          }
        }
      }
      res
    }
    CEG(a) => {
      // Greatest fixed point: Z = sat(a) & EX(Z)
      let sa = ctl_eval(model, rev_adj, a)
      let mut cur = sa.copy()
      let mut changed = true
      while changed {
        changed = false
        let next = Array::make(n, false)
        for s = 0; s < n; s = s + 1 {
          if cur[s] {
            let succs = model.adj[s]
            let mut has_succ = false
            for i = 0; i < succs.length(); i = i + 1 {
              if cur[succs[i]] {
                has_succ = true
                break
              }
            }
            next[s] = has_succ
            if !has_succ {
              changed = true
            }
          }
        }
        cur = next
      }
      cur
    }
    CAX(a) => ctl_eval(model, rev_adj, CNot(CEX(CNot(a))))
    CEF(a) => ctl_eval(model, rev_adj, CEU(CTrue, a))
    CAG(a) => ctl_eval(model, rev_adj, CNot(CEF(CNot(a))))
    CAF(a) => ctl_eval(model, rev_adj, CNot(CEG(CNot(a))))
    CAU(a, b) => {
      // A[a U b] = !E[!b U (!a & !b)] & !EG(!b)
      let nb = CNot(b)
      let na_nb = CAnd(CNot(a), nb)
      ctl_eval(model, rev_adj, CAnd(CNot(CEU(nb, na_nb)), CNot(CEG(nb))))
    }
  }
}

fn check_ctl(model : KripkeModel, f : Ctl) -> (Bool, Int) {
  let n = model.num_states
  let rev_adj : Array[Array[Int]] = Array::makei(n, fn(_) { [] })
  for u = 0; u < n; u = u + 1 {
    let succs = model.adj[u]
    for i = 0; i < succs.length(); i = i + 1 {
      rev_adj[succs[i]].push(u)
    }
  }
  let sat = ctl_eval(model, rev_adj, f)
  let mut sat_count = 0
  for i = 0; i < n; i = i + 1 {
    if sat[i] {
      sat_count = sat_count + 1
    }
  }
  let mut holds = true
  for i = 0; i < model.init_states.length(); i = i + 1 {
    if !sat[model.init_states[i]] {
      holds = false
    }
  }
  (holds, sat_count)
}
