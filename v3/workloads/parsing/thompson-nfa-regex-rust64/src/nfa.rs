use alloc::vec::Vec;
use fixedbitset::FixedBitSet;
use smallvec::SmallVec;

use crate::ast::{CharClass, PostOp, PostfixProgram};

pub const NONE_STATE: u32 = u32::MAX;

#[derive(Clone, Copy)]
pub enum State {
    Byte { byte: u8, out: u32 },
    Any { out: u32 },
    Class { class_id: u16, out: u32 },
    AnchorStart { out: u32 },
    AnchorEnd { out: u32 },
    Split { out1: u32, out2: u32 },
    Match,
}

#[derive(Clone, Copy)]
struct Frag {
    start: u32,
    out_list: usize, // index into out_chains via SmallVec or flat patching
}

struct PatchList {
    targets: SmallVec<[u32; 8]>,
}

pub struct ThompsonNfa {
    pub states: Vec<State>,
    pub classes: Vec<CharClass>,
    pub start: u32,
}

pub struct NfaSim {
    cur: FixedBitSet,
    next: FixedBitSet,
    visited: FixedBitSet,
    dfs: Vec<u32>,
}

impl NfaSim {
    pub fn new(n_states: usize) -> Self {
        Self {
            cur: FixedBitSet::with_capacity(n_states),
            next: FixedBitSet::with_capacity(n_states),
            visited: FixedBitSet::with_capacity(n_states),
            dfs: Vec::with_capacity(64),
        }
    }

    pub fn ensure_capacity(&mut self, n_states: usize) {
        if self.cur.len() < n_states {
            self.cur.grow(n_states);
            self.next.grow(n_states);
            self.visited.grow(n_states);
        }
    }
}

fn patch_state(states: &mut [State], idx: u32, target: u32) {
    // Low bit encodes which branch of Split: 0 -> out / out1, 1 -> out2
    let st_idx = (idx >> 1) as usize;
    let branch = idx & 1;
    match &mut states[st_idx] {
        State::Byte { out, .. } => *out = target,
        State::Any { out } => *out = target,
        State::Class { out, .. } => *out = target,
        State::AnchorStart { out } => *out = target,
        State::AnchorEnd { out } => *out = target,
        State::Split { out1, out2 } => {
            if branch == 0 {
                *out1 = target;
            } else {
                *out2 = target;
            }
        }
        State::Match => {}
    }
}

fn patch_all(states: &mut [State], list: &PatchList, target: u32) {
    for &p in &list.targets {
        patch_state(states, p, target);
    }
}

impl ThompsonNfa {
    pub fn compile(prog: PostfixProgram) -> Option<Self> {
        let mut states: Vec<State> = Vec::with_capacity(prog.ops.len() * 2 + 2);
        let mut patches: Vec<PatchList> = Vec::with_capacity(prog.ops.len() + 2);
        let mut frags: SmallVec<[Frag; 32]> = SmallVec::new();

        for op in prog.ops {
            match op {
                PostOp::Byte(b) => {
                    let s = states.len() as u32;
                    states.push(State::Byte { byte: b, out: NONE_STATE });
                    let pid = patches.len();
                    patches.push(PatchList { targets: SmallVec::from_slice(&[s << 1]) });
                    frags.push(Frag { start: s, out_list: pid });
                }
                PostOp::Any => {
                    let s = states.len() as u32;
                    states.push(State::Any { out: NONE_STATE });
                    let pid = patches.len();
                    patches.push(PatchList { targets: SmallVec::from_slice(&[s << 1]) });
                    frags.push(Frag { start: s, out_list: pid });
                }
                PostOp::Class(cid) => {
                    let s = states.len() as u32;
                    states.push(State::Class { class_id: cid, out: NONE_STATE });
                    let pid = patches.len();
                    patches.push(PatchList { targets: SmallVec::from_slice(&[s << 1]) });
                    frags.push(Frag { start: s, out_list: pid });
                }
                PostOp::AnchorStart => {
                    let s = states.len() as u32;
                    states.push(State::AnchorStart { out: NONE_STATE });
                    let pid = patches.len();
                    patches.push(PatchList { targets: SmallVec::from_slice(&[s << 1]) });
                    frags.push(Frag { start: s, out_list: pid });
                }
                PostOp::AnchorEnd => {
                    let s = states.len() as u32;
                    states.push(State::AnchorEnd { out: NONE_STATE });
                    let pid = patches.len();
                    patches.push(PatchList { targets: SmallVec::from_slice(&[s << 1]) });
                    frags.push(Frag { start: s, out_list: pid });
                }
                PostOp::Concat => {
                    let e2 = frags.pop()?;
                    let e1 = frags.pop()?;
                    patch_all(&mut states, &patches[e1.out_list], e2.start);
                    frags.push(Frag { start: e1.start, out_list: e2.out_list });
                }
                PostOp::Alt => {
                    let e2 = frags.pop()?;
                    let e1 = frags.pop()?;
                    let s = states.len() as u32;
                    states.push(State::Split { out1: e1.start, out2: e2.start });
                    let mut combined = SmallVec::<[u32; 8]>::new();
                    combined.extend_from_slice(&patches[e1.out_list].targets);
                    combined.extend_from_slice(&patches[e2.out_list].targets);
                    let pid = patches.len();
                    patches.push(PatchList { targets: combined });
                    frags.push(Frag { start: s, out_list: pid });
                }
                PostOp::Quest => {
                    let e = frags.pop()?;
                    let s = states.len() as u32;
                    states.push(State::Split { out1: e.start, out2: NONE_STATE });
                    patches[e.out_list].targets.push((s << 1) | 1);
                    frags.push(Frag { start: s, out_list: e.out_list });
                }
                PostOp::Star => {
                    let e = frags.pop()?;
                    let s = states.len() as u32;
                    states.push(State::Split { out1: e.start, out2: NONE_STATE });
                    patch_all(&mut states, &patches[e.out_list], s);
                    let pid = patches.len();
                    patches.push(PatchList { targets: SmallVec::from_slice(&[(s << 1) | 1]) });
                    frags.push(Frag { start: s, out_list: pid });
                }
                PostOp::Plus => {
                    let e = frags.pop()?;
                    let s = states.len() as u32;
                    states.push(State::Split { out1: e.start, out2: NONE_STATE });
                    patch_all(&mut states, &patches[e.out_list], s);
                    let pid = patches.len();
                    patches.push(PatchList { targets: SmallVec::from_slice(&[(s << 1) | 1]) });
                    frags.push(Frag { start: e.start, out_list: pid });
                }
            }
        }

        let root = frags.pop()?;
        if !frags.is_empty() {
            return None;
        }
        let match_state = states.len() as u32;
        states.push(State::Match);
        patch_all(&mut states, &patches[root.out_list], match_state);

        Some(Self {
            states,
            classes: prog.classes,
            start: root.start,
        })
    }

    fn epsilon_add(
        &self,
        set: &mut FixedBitSet,
        visited: &mut FixedBitSet,
        dfs: &mut Vec<u32>,
        start_state: u32,
        pos: usize,
        total_len: usize,
    ) {
        if start_state == NONE_STATE {
            return;
        }
        dfs.clear();
        dfs.push(start_state);
        while let Some(st) = dfs.pop() {
            let idx = st as usize;
            if visited.contains(idx) {
                continue;
            }
            visited.insert(idx);
            match self.states[idx] {
                State::Split { out1, out2 } => {
                    if out2 != NONE_STATE {
                        dfs.push(out2);
                    }
                    if out1 != NONE_STATE {
                        dfs.push(out1);
                    }
                }
                State::AnchorStart { out } => {
                    if pos == 0 && out != NONE_STATE {
                        dfs.push(out);
                    }
                }
                State::AnchorEnd { out } => {
                    if pos == total_len && out != NONE_STATE {
                        dfs.push(out);
                    }
                }
                _ => {
                    set.insert(idx);
                }
            }
        }
    }

    pub fn is_match_full(&self, sim: &mut NfaSim, input: &[u8]) -> bool {
        let n = self.states.len();
        sim.ensure_capacity(n);
        sim.cur.clear();
        sim.visited.clear();
        self.epsilon_add(&mut sim.cur, &mut sim.visited, &mut sim.dfs, self.start, 0, input.len());

        for (pos, &b) in input.iter().enumerate() {
            sim.next.clear();
            sim.visited.clear();
            let next_pos = pos + 1;
            for idx in sim.cur.ones() {
                match self.states[idx] {
                    State::Byte { byte, out } if byte == b => {
                        self.epsilon_add(&mut sim.next, &mut sim.visited, &mut sim.dfs, out, next_pos, input.len());
                    }
                    State::Any { out } if b != b'\n' => {
                        self.epsilon_add(&mut sim.next, &mut sim.visited, &mut sim.dfs, out, next_pos, input.len());
                    }
                    State::Class { class_id, out } if self.classes[class_id as usize].contains(b) => {
                        self.epsilon_add(&mut sim.next, &mut sim.visited, &mut sim.dfs, out, next_pos, input.len());
                    }
                    _ => {}
                }
            }
            core::mem::swap(&mut sim.cur, &mut sim.next);
            if sim.cur.is_clear() {
                return false;
            }
        }
        let match_idx = n - 1;
        sim.cur.contains(match_idx)
    }

    /// Unanchored search: returns true if any substring matches (runs in O(m*n)).
    pub fn find_any(&self, sim: &mut NfaSim, input: &[u8]) -> bool {
        let n = self.states.len();
        let match_idx = n - 1;
        sim.ensure_capacity(n);
        sim.cur.clear();
        sim.visited.clear();
        self.epsilon_add(&mut sim.cur, &mut sim.visited, &mut sim.dfs, self.start, 0, input.len());
        if sim.cur.contains(match_idx) {
            return true;
        }
        for (pos, &b) in input.iter().enumerate() {
            sim.next.clear();
            sim.visited.clear();
            let next_pos = pos + 1;
            for idx in sim.cur.ones() {
                match self.states[idx] {
                    State::Byte { byte, out } if byte == b => {
                        self.epsilon_add(&mut sim.next, &mut sim.visited, &mut sim.dfs, out, next_pos, input.len());
                    }
                    State::Any { out } if b != b'\n' => {
                        self.epsilon_add(&mut sim.next, &mut sim.visited, &mut sim.dfs, out, next_pos, input.len());
                    }
                    State::Class { class_id, out } if self.classes[class_id as usize].contains(b) => {
                        self.epsilon_add(&mut sim.next, &mut sim.visited, &mut sim.dfs, out, next_pos, input.len());
                    }
                    _ => {}
                }
            }
            // Inject fresh start state at every position for unanchored matching
            self.epsilon_add(&mut sim.next, &mut sim.visited, &mut sim.dfs, self.start, next_pos, input.len());
            core::mem::swap(&mut sim.cur, &mut sim.next);
            if sim.cur.is_clear() {
                continue;
            }
            if sim.cur.contains(match_idx) {
                return true;
            }
        }
        false
    }
}
