// ============================================================================
// Online Suffix Automaton (SAM) in WasmGC Structs with Sparse 256-Byte Edges
// ============================================================================

priv struct SamEdge {
  ch : Int
  mut to : SamState
  next : SamEdge?
}

priv struct SamState {
  id : Int
  len : Int
  first_pos : Int
  mut link : SamState?
  mut edges : SamEdge?
}

priv struct SuffixAutomaton {
  root : SamState
  mut last : SamState
  mut num_states : Int
  mut num_edges : Int
  mut num_clones : Int
}

fn SuffixAutomaton::new() -> SuffixAutomaton {
  let root : SamState = {
    id: 0,
    len: 0,
    first_pos: -1,
    link: None,
    edges: None,
  }
  {
    root,
    last: root,
    num_states: 1,
    num_edges: 0,
    num_clones: 0,
  }
}

fn SamState::get_edge(self : SamState, ch : Int) -> SamState? {
  let mut cur = self.edges
  while true {
    match cur {
      None => return None
      Some(e) => {
        if e.ch == ch {
          return Some(e.to)
        }
        cur = e.next
      }
    }
  }
  None
}

fn SuffixAutomaton::set_edge(self : SuffixAutomaton, st : SamState, ch : Int, target : SamState) -> Unit {
  let mut cur = st.edges
  while true {
    match cur {
      None => break
      Some(e) => {
        if e.ch == ch {
          e.to = target
          return
        }
        cur = e.next
      }
    }
  }
  st.edges = Some({ ch, to: target, next: st.edges })
  self.num_edges = self.num_edges + 1
}

fn SuffixAutomaton::clone_edges(self : SuffixAutomaton, src : SamState) -> SamEdge? {
  let mut head : SamEdge? = None
  let mut cur = src.edges
  while true {
    match cur {
      None => break
      Some(e) => {
        head = Some({ ch: e.ch, to: e.to, next: head })
        self.num_edges = self.num_edges + 1
        cur = e.next
      }
    }
  }
  head
}

fn SuffixAutomaton::add_char(self : SuffixAutomaton, ch : Int, pos : Int) -> Unit {
  let cur_id = self.num_states
  self.num_states = cur_id + 1
  let cur : SamState = {
    id: cur_id,
    len: self.last.len + 1,
    first_pos: pos,
    link: None,
    edges: None,
  }

  let mut p_opt : SamState? = Some(self.last)
  while true {
    match p_opt {
      None => break
      Some(p) => {
        match p.get_edge(ch) {
          Some(_) => break
          None => {
            self.set_edge(p, ch, cur)
            p_opt = p.link
          }
        }
      }
    }
  }

  match p_opt {
    None => cur.link = Some(self.root)
    Some(p) => {
      let q = p.get_edge(ch).unwrap()
      if p.len + 1 == q.len {
        cur.link = Some(q)
      } else {
        let clone_id = self.num_states
        self.num_states = clone_id + 1
        self.num_clones = self.num_clones + 1
        let clone : SamState = {
          id: clone_id,
          len: p.len + 1,
          first_pos: q.first_pos,
          link: q.link,
          edges: self.clone_edges(q),
        }
        let mut walk : SamState? = Some(p)
        while true {
          match walk {
            None => break
            Some(w) => {
              match w.get_edge(ch) {
                Some(tgt) => {
                  if tgt.id == q.id {
                    self.set_edge(w, ch, clone)
                    walk = w.link
                  } else {
                    break
                  }
                }
                None => break
              }
            }
          }
        }
        q.link = Some(clone)
        cur.link = Some(clone)
      }
    }
  }
  self.last = cur
}
