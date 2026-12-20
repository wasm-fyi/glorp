use alloc::vec;
use alloc::vec::Vec;
use fixedbitset::FixedBitSet;

use crate::regex::Nfa;

pub const DEAD_STATE: u16 = u16::MAX;

/// Deterministic Finite Automaton over alphabet 0..alphabet_size.
/// Transitions are stored flat: trans[state * alphabet_size + sym] = next_state or DEAD_STATE.
pub struct Dfa {
    pub num_states: usize,
    pub alphabet_size: usize,
    pub start: u16,
    pub accepting: FixedBitSet,
    pub trans: Vec<u16>,
}

impl Dfa {
    #[inline]
    pub fn step(&self, state: u16, sym: usize) -> u16 {
        self.trans[state as usize * self.alphabet_size + sym]
    }

    pub fn accepts(&self, seq: &[u8]) -> bool {
        let mut s = self.start;
        for &sym in seq {
            s = self.step(s, sym as usize);
            if s == DEAD_STATE {
                return false;
            }
        }
        self.accepting.contains(s as usize)
    }

    pub fn from_nfa(nfa: &Nfa) -> Self {
        let n = nfa.states.len();
        let sigma = nfa.alphabet_size;

        // Precompute epsilon closure for each NFA state
        let mut eps_closures: Vec<FixedBitSet> = Vec::with_capacity(n);
        let mut stack: Vec<usize> = Vec::with_capacity(n);
        for s in 0..n {
            let mut closure = FixedBitSet::with_capacity(n);
            closure.insert(s);
            stack.clear();
            stack.push(s);
            while let Some(u) = stack.pop() {
                for &v in &nfa.states[u].eps {
                    if !closure.contains(v) {
                        closure.insert(v);
                        stack.push(v);
                    }
                }
            }
            eps_closures.push(closure);
        }

        // Subset construction
        let mut subsets: Vec<FixedBitSet> = Vec::new();
        let mut trans: Vec<u16> = Vec::new();
        let mut queue: Vec<usize> = Vec::new();

        subsets.push(eps_closures[nfa.start].clone());
        queue.push(0);

        let mut head = 0usize;
        while head < queue.len() {
            let d_id = queue[head];
            head += 1;
            let cur_set = subsets[d_id].clone();

            for sym in 0..sigma {
                let mut next_set = FixedBitSet::with_capacity(n);
                let mut empty = true;
                for u in cur_set.ones() {
                    for &(t_sym, v) in &nfa.states[u].trans {
                        if t_sym as usize == sym {
                            next_set.union_with(&eps_closures[v]);
                            empty = false;
                        }
                    }
                }
                if empty {
                    trans.push(DEAD_STATE);
                } else {
                    let target_id = if let Some(idx) = subsets.iter().position(|s| s == &next_set) {
                        idx
                    } else {
                        let new_id = subsets.len();
                        subsets.push(next_set);
                        queue.push(new_id);
                        new_id
                    };
                    trans.push(target_id as u16);
                }
            }
        }

        let num_raw = subsets.len();
        let mut accepting = FixedBitSet::with_capacity(num_raw);
        for (i, s) in subsets.iter().enumerate() {
            if s.contains(nfa.accept) {
                accepting.insert(i);
            }
        }

        let raw = Dfa {
            num_states: num_raw,
            alphabet_size: sigma,
            start: 0,
            accepting,
            trans,
        };
        raw.minimize()
    }

    /// Trims states that cannot reach an accepting state, then performs Moore partition refinement minimization.
    pub fn minimize(&self) -> Self {
        let n = self.num_states;
        let sigma = self.alphabet_size;
        if n == 0 {
            return Dfa {
                num_states: 0,
                alphabet_size: sigma,
                start: 0,
                accepting: FixedBitSet::new(),
                trans: Vec::new(),
            };
        }

        // Backward reachability to identify co-accessible (live) states
        let mut rev_adj: Vec<Vec<usize>> = vec![Vec::new(); n];
        for u in 0..n {
            for sym in 0..sigma {
                let v = self.trans[u * sigma + sym];
                if v != DEAD_STATE {
                    rev_adj[v as usize].push(u);
                }
            }
        }
        let mut live = FixedBitSet::with_capacity(n);
        let mut q: Vec<usize> = Vec::new();
        for s in self.accepting.ones() {
            live.insert(s);
            q.push(s);
        }
        let mut hd = 0usize;
        while hd < q.len() {
            let v = q[hd];
            hd += 1;
            for &u in &rev_adj[v] {
                if !live.contains(u) {
                    live.insert(u);
                    q.push(u);
                }
            }
        }

        if !live.contains(self.start as usize) {
            return Dfa {
                num_states: 1,
                alphabet_size: sigma,
                start: 0,
                accepting: FixedBitSet::with_capacity(1),
                trans: vec![DEAD_STATE; sigma],
            };
        }

        // Re-index live states
        let mut old_to_live = vec![u16::MAX; n];
        let mut live_list: Vec<usize> = Vec::new();
        for u in 0..n {
            if live.contains(u) {
                old_to_live[u] = live_list.len() as u16;
                live_list.push(u);
            }
        }
        let m = live_list.len();

        // Moore minimization on live states: class 0 = non-accepting, class 1 = accepting
        let mut cls = vec![0u16; m];
        let mut has_non = false;
        let mut has_acc = false;
        for (i, &orig) in live_list.iter().enumerate() {
            if self.accepting.contains(orig) {
                cls[i] = 1;
                has_acc = true;
            } else {
                cls[i] = 0;
                has_non = true;
            }
        }
        let mut num_cls = if has_non && has_acc { 2 } else { 1 };
        if !has_non {
            for c in cls.iter_mut() {
                *c = 0;
            }
        }

        let mut next_cls = vec![0u16; m];
        let mut sigs: Vec<(Vec<u16>, usize)> = Vec::with_capacity(m);
        loop {
            sigs.clear();
            for (i, &orig) in live_list.iter().enumerate() {
                let mut sig = Vec::with_capacity(sigma + 1);
                sig.push(cls[i]);
                for sym in 0..sigma {
                    let v = self.trans[orig * sigma + sym];
                    if v == DEAD_STATE || !live.contains(v as usize) {
                        sig.push(DEAD_STATE);
                    } else {
                        sig.push(cls[old_to_live[v as usize] as usize]);
                    }
                }
                sigs.push((sig, i));
            }
            sigs.sort_by(|a, b| a.0.cmp(&b.0));

            let mut new_num_cls = 0u16;
            for k in 0..m {
                if k == 0 || sigs[k].0 != sigs[k - 1].0 {
                    new_num_cls += 1;
                }
                next_cls[sigs[k].1] = new_num_cls - 1;
            }
            cls.copy_from_slice(&next_cls);
            if new_num_cls as usize == num_cls {
                break;
            }
            num_cls = new_num_cls as usize;
        }

        let new_start = cls[old_to_live[self.start as usize] as usize];
        let mut new_accepting = FixedBitSet::with_capacity(num_cls);
        let mut new_trans = vec![DEAD_STATE; num_cls * sigma];
        let mut filled = vec![false; num_cls];

        for (i, &orig) in live_list.iter().enumerate() {
            let c = cls[i] as usize;
            if !filled[c] {
                filled[c] = true;
                if self.accepting.contains(orig) {
                    new_accepting.insert(c);
                }
                for sym in 0..sigma {
                    let v = self.trans[orig * sigma + sym];
                    if v != DEAD_STATE && live.contains(v as usize) {
                        new_trans[c * sigma + sym] = cls[old_to_live[v as usize] as usize];
                    }
                }
            }
        }

        Dfa {
            num_states: num_cls,
            alphabet_size: sigma,
            start: new_start,
            accepting: new_accepting,
            trans: new_trans,
        }
    }
}
