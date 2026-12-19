// ============================================================================
// Larsson-Moffat Re-Pair Grammar Construction Engine
// ============================================================================

priv struct Rule {
  left : Int
  right : Int
}

priv struct RepairGrammar {
  rules : Array[Rule]
  top : Array[Int]
  replacements : Int
}

priv struct RepairState {
  pq : BucketPQueue
  pairs : @hashmap.HashMap[Int64, PairRecord]
}

fn RepairState::new() -> RepairState {
  { pq: BucketPQueue::new(), pairs: @hashmap.HashMap([]) }
}

fn RepairState::link_occ(self : RepairState, node : TokenNode) -> Unit {
  if node.sym < 0 || node.pair_key != -1L {
    return
  }
  match node.next {
    None => ()
    Some(nxt) => {
      if nxt.sym < 0 {
        return
      }
      let key = make_pair_key(node.sym, nxt.sym)
      let rec = match self.pairs.get(key) {
        Some(r) => r
        None => {
          let r = PairRecord::new(key, node.sym, nxt.sym)
          self.pairs.set(key, r)
          r
        }
      }
      let old_head = rec.first_occ
      node.hp_prev = None
      node.hp_next = old_head
      match old_head {
        Some(h) => h.hp_prev = Some(node)
        None => ()
      }
      rec.first_occ = Some(node)
      node.pair_key = key
      rec.count = rec.count + 1
      self.pq.update(rec)
    }
  }
}

fn RepairState::unlink_occ(self : RepairState, node : TokenNode) -> Unit {
  let key = node.pair_key
  if key == -1L {
    return
  }
  match self.pairs.get(key) {
    None => {
      node.hp_prev = None
      node.hp_next = None
      node.pair_key = -1L
    }
    Some(rec) => {
      match node.hp_prev {
        Some(p) => p.hp_next = node.hp_next
        None => rec.first_occ = node.hp_next
      }
      match node.hp_next {
        Some(n) => n.hp_prev = node.hp_prev
        None => ()
      }
      node.hp_prev = None
      node.hp_next = None
      node.pair_key = -1L
      rec.count = rec.count - 1
      self.pq.update(rec)
      if rec.count == 0 {
        self.pairs.remove(key)
      }
    }
  }
}

fn repair_compress(input : Bytes) -> RepairGrammar {
  let n = input.length()
  if n == 0 {
    return { rules: [], top: [], replacements: 0 }
  }
  let head = TokenNode::new(input[0].to_int())
  let mut tail = head
  for i = 1; i < n; i = i + 1 {
    let node = TokenNode::new(input[i].to_int())
    tail.next = Some(node)
    node.prev = Some(tail)
    tail = node
  }

  let st = RepairState::new()
  let mut cur : TokenNode? = Some(head)
  while true {
    match cur {
      None => break
      Some(node) => {
        st.link_occ(node)
        cur = node.next
      }
    }
  }

  let rules : Array[Rule] = []
  let mut next_sym = 256
  let mut replacements = 0

  while true {
    match st.pq.pop_max() {
      None => break
      Some(rec) => {
        if rec.count < 2 {
          break
        }
        let a = rec.left
        let b = rec.right
        let new_sym = next_sym
        next_sym = next_sym + 1
        rules.push({ left: a, right: b })

        while true {
          match rec.first_occ {
            None => break
            Some(u) => {
              // Remove u from this pair record before mutating neighbors
              st.unlink_occ(u)
              match u.next {
                None => ()
                Some(v) => {
                  if u.sym != a || v.sym != b {
                    continue
                  }
                  // Unregister adjacent digrams affected by merging (u, v) -> new_sym
                  match u.prev {
                    Some(p) => st.unlink_occ(p)
                    None => ()
                  }
                  st.unlink_occ(v)

                  // Replace u with new_sym and splice v out of doubly-linked list
                  u.sym = new_sym
                  let after = v.next
                  u.next = after
                  match after {
                    Some(w) => w.prev = Some(u)
                    None => ()
                  }
                  v.sym = -1
                  v.prev = None
                  v.next = None

                  // Register newly formed digrams (u.prev, u) and (u, u.next)
                  match u.prev {
                    Some(p) => st.link_occ(p)
                    None => ()
                  }
                  st.link_occ(u)
                  replacements = replacements + 1
                }
              }
            }
          }
        }
        st.pairs.remove(rec.key)
      }
    }
  }

  let top : Array[Int] = []
  let mut walk : TokenNode? = Some(head)
  while true {
    match walk {
      None => break
      Some(node) => {
        if node.sym >= 0 {
          top.push(node.sym)
        }
        walk = node.next
      }
    }
  }

  { rules, top, replacements }
}
