// ============================================================================
// Nevill-Manning Sequitur Online CFG Inference Engine
// ============================================================================

priv struct Sequitur {
  root : Rule
  rules : Array[Rule]
  digrams : @hashmap.HashMap[Int64, SymNode]
  mut next_uid : Int
  mut next_rule_id : Int
  mut rules_created : Int
  mut rules_expanded : Int
}

fn Sequitur::new() -> Sequitur {
  let root : Rule = { id: 0, count: 1, alive: true, guard_node: None }
  let _ = SymNode::new_guard(0, root)
  {
    root,
    rules: [root],
    digrams: @hashmap.HashMap([]),
    next_uid: 1,
    next_rule_id: 1,
    rules_created: 0,
    rules_expanded: 0,
  }
}

fn Sequitur::alloc_rule(self : Sequitur) -> Rule {
  let id = self.next_rule_id
  self.next_rule_id = id + 1
  let r : Rule = { id, count: 0, alive: true, guard_node: None }
  let uid = self.next_uid
  self.next_uid = uid + 1
  let _ = SymNode::new_guard(uid, r)
  self.rules.push(r)
  self.rules_created = self.rules_created + 1
  r
}

fn Sequitur::clone_sym(self : Sequitur, s : SymNode) -> SymNode {
  let uid = self.next_uid
  self.next_uid = uid + 1
  if s.is_nonterminal {
    SymNode::new_nonterminal(uid, s.rule_ref.unwrap())
  } else {
    SymNode::new_terminal(uid, s.val)
  }
}

fn Sequitur::delete_digram(self : Sequitur, node : SymNode) -> Unit {
  if node.is_guard {
    return
  }
  match node.next {
    None => ()
    Some(nxt) => {
      if nxt.is_guard {
        return
      }
      let k = digram_key(node, nxt)
      match self.digrams.get(k) {
        Some(existing) => {
          if existing.uid == node.uid {
            self.digrams.remove(k)
          }
        }
        None => ()
      }
    }
  }
}

fn Sequitur::insert_after(self : Sequitur, target : SymNode, new_node : SymNode) -> Unit {
  let nxt = target.next.unwrap()
  self.delete_digram(target)
  new_node.prev = Some(target)
  new_node.next = Some(nxt)
  target.next = Some(new_node)
  nxt.prev = Some(new_node)
  if new_node.is_nonterminal {
    let r = new_node.rule_ref.unwrap()
    r.count = r.count + 1
  }
}

fn Sequitur::unlink_node(self : Sequitur, node : SymNode) -> SymNode {
  let prv = node.prev.unwrap()
  let nxt = node.next.unwrap()
  self.delete_digram(prv)
  self.delete_digram(node)
  prv.next = Some(nxt)
  nxt.prev = Some(prv)
  node.prev = None
  node.next = None
  if node.is_nonterminal {
    let r = node.rule_ref.unwrap()
    r.count = r.count - 1
  }
  prv
}

fn Sequitur::expand_rule(self : Sequitur, nt : SymNode) -> Unit {
  let r = nt.rule_ref.unwrap()
  if !r.alive || r.id == 0 {
    return
  }
  let g = r.guard_node.unwrap()
  let first = g.next.unwrap()
  let last = g.prev.unwrap()
  let left = nt.prev.unwrap()
  let right = nt.next.unwrap()

  // Remove digrams touching nt
  self.delete_digram(left)
  self.delete_digram(nt)

  // Splice [first .. last] in place of nt (preserving interior digram table links!)
  left.next = Some(first)
  first.prev = Some(left)
  last.next = Some(right)
  right.prev = Some(last)

  nt.prev = None
  nt.next = None
  r.count = 0
  r.alive = false
  g.prev = Some(g)
  g.next = Some(g)
  self.rules_expanded = self.rules_expanded + 1

  let _ = self.check(left)
  let _ = self.check(last)
}

fn Sequitur::check_utility(self : Sequitur, node : SymNode) -> Unit {
  if node.is_nonterminal {
    let r = node.rule_ref.unwrap()
    if r.alive && r.id != 0 && r.count == 1 {
      self.expand_rule(node)
    }
  }
}

fn Sequitur::substitute(self : Sequitur, node : SymNode, r : Rule) -> SymNode {
  let p1 = self.unlink_node(node)
  let second = p1.next.unwrap()
  let prev = self.unlink_node(second)

  let uid = self.next_uid
  self.next_uid = uid + 1
  let nt = SymNode::new_nonterminal(uid, r)
  self.insert_after(prev, nt)

  if !self.check(prev) {
    let _ = self.check(nt)
  }
  nt
}

fn Sequitur::match_digram(self : Sequitur, ss : SymNode, m : SymNode) -> Unit {
  let m_prev = m.prev.unwrap()
  let m_next = m.next.unwrap()
  let m_next2 = m_next.next.unwrap()

  if m_prev.is_guard && m_next2.is_guard {
    // Existing rule's entire body matches (ss, ss.next)
    let r = m_prev.rule_ref.unwrap()
    let _ = self.substitute(ss, r)
    let g = r.guard_node.unwrap()
    let r_first = g.next.unwrap()
    if !r_first.is_guard {
      self.check_utility(r_first)
    }
    let r_last = g.prev.unwrap()
    if !r_last.is_guard && r_last.uid != r_first.uid {
      self.check_utility(r_last)
    }
  } else {
    // Create a new rule r -> (ss, ss.next)
    let r = self.alloc_rule()
    let g = r.guard_node.unwrap()
    let c1 = self.clone_sym(ss)
    let c2 = self.clone_sym(ss.next.unwrap())
    self.insert_after(g, c1)
    self.insert_after(c1, c2)

    // Register r's digram before substituting m and ss
    self.digrams.set(digram_key(c1, c2), c1)

    let _ = self.substitute(m, r)
    let _ = self.substitute(ss, r)

    // Enforce Rule Utility if c1 or c2 had refcount drop to 1
    if r.alive {
      let rf = g.next.unwrap()
      if !rf.is_guard {
        self.check_utility(rf)
      }
      if r.alive {
        let rl = g.prev.unwrap()
        if !rl.is_guard && rl.uid != rf.uid {
          self.check_utility(rl)
        }
      }
    }
  }
}

fn Sequitur::check(self : Sequitur, node : SymNode) -> Bool {
  if node.is_guard {
    return false
  }
  match node.next {
    None => false
    Some(nxt) => {
      if nxt.is_guard {
        return false
      }
      let k = digram_key(node, nxt)
      match self.digrams.get(k) {
        None => {
          self.digrams.set(k, node)
          false
        }
        Some(m) => {
          let m_nxt = m.next.unwrap()
          // Guard against overlapping digram (e.g. "aaa")
          if m.uid == node.uid || m_nxt.uid == node.uid || nxt.uid == m.uid {
            return false
          }
          // Guard against stale entry
          if m.is_guard || m_nxt.is_guard || digram_key(m, m_nxt) != k {
            self.digrams.set(k, node)
            return false
          }
          self.match_digram(node, m)
          true
        }
      }
    }
  }
}

fn Sequitur::append_byte(self : Sequitur, b : Int) -> Unit {
  let g = self.root.guard_node.unwrap()
  let last = g.prev.unwrap()
  let uid = self.next_uid
  self.next_uid = uid + 1
  let node = SymNode::new_terminal(uid, b)
  self.insert_after(last, node)
  let _ = self.check(last)
}

fn Sequitur::expand_to_bytes(self : Sequitur) -> Bytes {
  let out = @buffer.Buffer(capacity=4096)
  let stack : Array[SymNode] = []
  let push_rule_rev = (r : Rule) => {
    let g = r.guard_node.unwrap()
    let mut cur = g.prev.unwrap()
    while !cur.is_guard {
      stack.push(cur)
      cur = cur.prev.unwrap()
    }
  }
  push_rule_rev(self.root)
  while stack.length() > 0 {
    let s = stack.pop().unwrap()
    if s.is_nonterminal {
      push_rule_rev(s.rule_ref.unwrap())
    } else {
      out.write_byte(s.val.to_byte())
    }
  }
  out.to_bytes()
}

fn Sequitur::verify_invariants(self : Sequitur) -> Bool {
  let seen : @hashmap.HashMap[Int64, Int] = @hashmap.HashMap([])
  for i = 0; i < self.rules.length(); i = i + 1 {
    let r = self.rules[i]
    if !r.alive {
      continue
    }
    if r.id != 0 && r.count < 2 {
      return false
    }
    let g = r.guard_node.unwrap()
    let mut cur = g.next.unwrap()
    let mut len = 0
    while !cur.is_guard {
      len = len + 1
      let nxt = cur.next.unwrap()
      if !nxt.is_guard {
        let k = digram_key(cur, nxt)
        // Allow overlapping self-digram like "aaa" only if adjacent
        match seen.get(k) {
          Some(prev_uid) => {
            if prev_uid != cur.prev.unwrap().uid {
              return false
            }
          }
          None => seen.set(k, cur.uid)
        }
      }
      cur = nxt
    }
    if r.id != 0 && len < 2 {
      return false
    }
  }
  true
}
