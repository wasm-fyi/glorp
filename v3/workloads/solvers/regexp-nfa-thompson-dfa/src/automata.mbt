// Thompson e-NFA construction, e-NFA simulation, and Rabin-Scott subset construction to complete DFA

priv struct NfaState {
  eps : Array[Int]
  sym_mask : UInt
  sym_target : Int // -1 if none
}

priv struct Nfa {
  states : Array[NfaState]
  start : Int
  accept : Int
}

fn nfa_new_state(states : Array[NfaState]) -> Int {
  let id = states.length()
  states.push({ eps: [], sym_mask: 0U, sym_target: -1 })
  id
}

fn thompson_build(r : Regex, states : Array[NfaState]) -> (Int, Int) {
  match r {
    REmpty => {
      let s = nfa_new_state(states)
      let e = nfa_new_state(states)
      (s, e)
    }
    REps => {
      let s = nfa_new_state(states)
      let e = nfa_new_state(states)
      states[s].eps.push(e)
      (s, e)
    }
    RSym(mask) => {
      let s = nfa_new_state(states)
      let e = nfa_new_state(states)
      states[s] = { eps: [], sym_mask: mask, sym_target: e }
      (s, e)
    }
    RConcat(a, b) => {
      let (s1, e1) = thompson_build(a, states)
      let (s2, e2) = thompson_build(b, states)
      states[e1].eps.push(s2)
      (s1, e2)
    }
    RAlt(a, b) => {
      let s = nfa_new_state(states)
      let e = nfa_new_state(states)
      let (s1, e1) = thompson_build(a, states)
      let (s2, e2) = thompson_build(b, states)
      states[s].eps.push(s1)
      states[s].eps.push(s2)
      states[e1].eps.push(e)
      states[e2].eps.push(e)
      (s, e)
    }
    RStar(a) => {
      let s = nfa_new_state(states)
      let e = nfa_new_state(states)
      let (s1, e1) = thompson_build(a, states)
      states[s].eps.push(s1)
      states[s].eps.push(e)
      states[e1].eps.push(s1)
      states[e1].eps.push(e)
      (s, e)
    }
  }
}

fn nfa_from_regex(r : Regex) -> Nfa {
  let states : Array[NfaState] = []
  let (start, accept) = thompson_build(r, states)
  { states, start, accept }
}

fn eps_closure(nfa : Nfa, seeds : Array[Int]) -> Array[Int] {
  let n = nfa.states.length()
  let seen = Array::make(n, false)
  let stack : Array[Int] = []
  let out : Array[Int] = []
  for i = 0; i < seeds.length(); i = i + 1 {
    let s = seeds[i]
    if !seen[s] {
      seen[s] = true
      stack.push(s)
      out.push(s)
    }
  }
  while stack.length() > 0 {
    let u = stack.pop().unwrap()
    let eps = nfa.states[u].eps
    for i = 0; i < eps.length(); i = i + 1 {
      let v = eps[i]
      if !seen[v] {
        seen[v] = true
        stack.push(v)
        out.push(v)
      }
    }
  }
  out.sort()
  out
}

fn nfa_matches(nfa : Nfa, syms : Array[Int]) -> Bool {
  let mut curr = eps_closure(nfa, [nfa.start])
  for i = 0; i < syms.length(); i = i + 1 {
    let bit = 1U << syms[i]
    let next_seeds : Array[Int] = []
    for k = 0; k < curr.length(); k = k + 1 {
      let st = nfa.states[curr[k]]
      if st.sym_target >= 0 && (st.sym_mask & bit) != 0U {
        next_seeds.push(st.sym_target)
      }
    }
    curr = eps_closure(nfa, next_seeds)
    if curr.length() == 0 {
      return false
    }
  }
  curr.contains(nfa.accept)
}

priv struct Dfa {
  num_states : Int
  init : Int
  trans : Array[Array[Int]] // [state][sym] -> next_state
  accepting : Array[Bool]
}

#derive(Eq, Hash)
priv struct StateSetKey {
  ids : Array[Int]
}

fn nfa_to_dfa(nfa : Nfa) -> Dfa {
  let s0 = eps_closure(nfa, [nfa.start])
  let set_to_id : @hashmap.HashMap[StateSetKey, Int] = @hashmap.HashMap([])
  let sets : Array[Array[Int]] = [s0]
  set_to_id.set({ ids: s0 }, 0)

  let trans : Array[Array[Int]] = []
  let accepting : Array[Bool] = []
  let q : @deque.Deque[Int] = @deque.Deque([])
  q.push_back(0)

  while !q.is_empty() {
    let sid = q.pop_front().unwrap()
    let set = sets[sid]
    while accepting.length() <= sid {
      accepting.push(false)
      trans.push(Array::make(alpha_size, 0))
    }
    accepting[sid] = set.contains(nfa.accept)

    for sym = 0; sym < alpha_size; sym = sym + 1 {
      let bit = 1U << sym
      let seeds : Array[Int] = []
      for k = 0; k < set.length(); k = k + 1 {
        let st = nfa.states[set[k]]
        if st.sym_target >= 0 && (st.sym_mask & bit) != 0U {
          seeds.push(st.sym_target)
        }
      }
      let next_set = eps_closure(nfa, seeds)
      let key : StateSetKey = { ids: next_set }
      let dst = match set_to_id.get(key) {
        Some(id) => id
        None => {
          let id = sets.length()
          set_to_id.set(key, id)
          sets.push(next_set)
          q.push_back(id)
          id
        }
      }
      trans[sid][sym] = dst
    }
  }

  { num_states: sets.length(), init: 0, trans, accepting }
}

fn dfa_matches(dfa : Dfa, syms : Array[Int]) -> Bool {
  let mut s = dfa.init
  for i = 0; i < syms.length(); i = i + 1 {
    s = dfa.trans[s][syms[i]]
  }
  dfa.accepting[s]
}
