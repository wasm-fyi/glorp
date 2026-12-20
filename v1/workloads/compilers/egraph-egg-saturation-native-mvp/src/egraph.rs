//! Hashconsed E-Graph arena with upward congruence-closure (`rebuild`),
//! plus a known-bits + constant-folding semilattice analysis (`BitAnalysis`).

use crate::lang::{ENode, Op, RecExpr};
use crate::union_find::{Id, UnionFind};
use rustc_hash::{FxHashMap, FxHashSet};

/// Abstract domain combining exact constant propagation and bit-level known-zero / known-one tracking.
#[derive(Debug, Copy, Clone, PartialEq, Eq)]
pub struct BitData {
    pub constant: Option<u32>,
    /// Bit `i` is 1 if bit `i` is proven to be 0.
    pub known_zero: u32,
    /// Bit `i` is 1 if bit `i` is proven to be 1.
    pub known_one: u32,
}

impl BitData {
    pub const UNKNOWN: Self = Self {
        constant: None,
        known_zero: 0,
        known_one: 0,
    };

    #[inline]
    pub fn exact(v: u32) -> Self {
        Self {
            constant: Some(v),
            known_zero: !v,
            known_one: v,
        }
    }

    #[inline]
    pub fn from_known(known_zero: u32, known_one: u32) -> Self {
        // Guard against inconsistent bitmasks (should never happen in sound rewrites).
        let conflict = known_zero & known_one;
        let kz = known_zero & !conflict;
        let ko = known_one & !conflict;
        let constant = if (kz | ko) == u32::MAX {
            Some(ko)
        } else {
            None
        };
        Self {
            constant,
            known_zero: kz,
            known_one: ko,
        }
    }

    #[inline]
    pub fn is_nonzero(self) -> bool {
        self.known_one != 0
    }

    #[inline]
    pub fn is_power_of_two(self) -> Option<u32> {
        let c = self.constant?;
        if c != 0 && (c & (c - 1)) == 0 {
            Some(c.trailing_zeros())
        } else {
            None
        }
    }

    /// Semilattice join (merges information from two equivalent e-nodes/e-classes).
    pub fn merge(self, other: Self) -> (Self, bool) {
        let constant = self.constant.or(other.constant);
        let kz = self.known_zero | other.known_zero;
        let ko = self.known_one | other.known_one;
        let merged = if let Some(c) = constant {
            Self::exact(c)
        } else {
            Self::from_known(kz, ko)
        };
        (merged, merged != self)
    }

    /// Abstract transfer function over an `ENode` given child `BitData`.
    pub fn transfer(node: &ENode, children: &[BitData]) -> Self {
        match node.op {
            Op::Const => Self::exact(node.payload),
            Op::Var => Self::UNKNOWN,
            _ => {
                // Exact constant folding if all children are constant
                let mut vals = [0u32; 3];
                let mut all_const = true;
                for (i, c) in children.iter().enumerate() {
                    if let Some(v) = c.constant {
                        vals[i] = v;
                    } else {
                        all_const = false;
                        break;
                    }
                }
                if all_const {
                    if let Some(res) = node.eval_op(&vals[..children.len()]) {
                        return Self::exact(res);
                    }
                }
                // Known-bits abstract transfer for bitwise & shift operations
                match node.op {
                    Op::Not => Self::from_known(children[0].known_one, children[0].known_zero),
                    Op::And => {
                        let a = children[0];
                        let b = children[1];
                        Self::from_known(
                            a.known_zero | b.known_zero,
                            a.known_one & b.known_one,
                        )
                    }
                    Op::Or => {
                        let a = children[0];
                        let b = children[1];
                        Self::from_known(
                            a.known_zero & b.known_zero,
                            a.known_one | b.known_one,
                        )
                    }
                    Op::Xor => {
                        let a = children[0];
                        let b = children[1];
                        Self::from_known(
                            (a.known_zero & b.known_zero) | (a.known_one & b.known_one),
                            (a.known_zero & b.known_one) | (a.known_one & b.known_zero),
                        )
                    }
                    Op::Shl => {
                        if let Some(sh) = children[1].constant {
                            let s = sh & 31;
                            let low_zeros = if s == 0 { 0 } else { (1u32 << s) - 1 };
                            Self::from_known(
                                (children[0].known_zero << s) | low_zeros,
                                children[0].known_one << s,
                            )
                        } else {
                            Self::UNKNOWN
                        }
                    }
                    Op::ShrU => {
                        if let Some(sh) = children[1].constant {
                            let s = sh & 31;
                            let high_zeros = if s == 0 { 0 } else { !((1u32 << (32 - s)) - 1) };
                            Self::from_known(
                                (children[0].known_zero >> s) | high_zeros,
                                children[0].known_one >> s,
                            )
                        } else {
                            Self::UNKNOWN
                        }
                    }
                    Op::Add => {
                        // Trailing known zeros propagate through addition
                        let tz_a = children[0].known_zero.trailing_ones();
                        let tz_b = children[1].known_zero.trailing_ones();
                        let tz = tz_a.min(tz_b);
                        let mask = if tz >= 32 {
                            u32::MAX
                        } else {
                            (1u32 << tz) - 1
                        };
                        Self::from_known(mask, 0)
                    }
                    Op::Mul => {
                        let tz_a = children[0].known_zero.trailing_ones();
                        let tz_b = children[1].known_zero.trailing_ones();
                        let tz = (tz_a + tz_b).min(32);
                        let mask = if tz >= 32 {
                            u32::MAX
                        } else {
                            (1u32 << tz) - 1
                        };
                        Self::from_known(mask, 0)
                    }
                    Op::Eq => Self::from_known(!1u32, 0),
                    Op::Select => {
                        if let Some(cond) = children[0].constant {
                            if cond != 0 {
                                children[1]
                            } else {
                                children[2]
                            }
                        } else {
                            Self::from_known(
                                children[1].known_zero & children[2].known_zero,
                                children[1].known_one & children[2].known_one,
                            )
                        }
                    }
                    _ => Self::UNKNOWN,
                }
            }
        }
    }
}

#[derive(Debug, Clone)]
pub struct EClass {
    pub id: Id,
    pub nodes: Vec<ENode>,
    pub data: BitData,
    pub parents: Vec<(ENode, Id)>,
}

pub struct EGraph {
    pub unionfind: UnionFind,
    pub classes: FxHashMap<Id, EClass>,
    pub hashcons: FxHashMap<ENode, Id>,
    pub worklist: Vec<Id>,
    pub analysis_pending: Vec<(ENode, Id)>,
    pub total_unions: u64,
    pub total_rebuilds: u64,
}

impl EGraph {
    pub fn new() -> Self {
        Self {
            unionfind: UnionFind::new(),
            classes: FxHashMap::default(),
            hashcons: FxHashMap::default(),
            worklist: Vec::new(),
            analysis_pending: Vec::new(),
            total_unions: 0,
            total_rebuilds: 0,
        }
    }

    #[inline]
    pub fn find(&self, id: Id) -> Id {
        self.unionfind.find(id)
    }

    #[inline]
    pub fn find_mut(&mut self, id: Id) -> Id {
        self.unionfind.find_mut(id)
    }

    #[inline]
    pub fn total_size(&self) -> usize {
        self.hashcons.len()
    }

    #[inline]
    pub fn number_of_classes(&self) -> usize {
        self.classes.len()
    }

    #[inline]
    pub fn canonicalize(&mut self, node: &mut ENode) {
        for c in node.children.iter_mut() {
            *c = self.unionfind.find_mut(*c);
        }
    }

    #[inline]
    pub fn canonicalize_ref(&self, node: &ENode) -> ENode {
        let mut n = node.clone();
        for c in n.children.iter_mut() {
            *c = self.unionfind.find(*c);
        }
        n
    }

    pub fn lookup(&self, node: &ENode) -> Option<Id> {
        let canon = self.canonicalize_ref(node);
        self.hashcons.get(&canon).map(|&id| self.find(id))
    }

    pub fn add(&mut self, mut node: ENode) -> Id {
        self.canonicalize(&mut node);
        if let Some(&id) = self.hashcons.get(&node) {
            return self.find_mut(id);
        }
        let id = self.unionfind.make_set();
        let mut child_data = [BitData::UNKNOWN; 3];
        for (i, &c) in node.children.iter().enumerate() {
            child_data[i] = self.classes[&c].data;
        }
        let data = BitData::transfer(&node, &child_data[..node.children.len()]);

        // Register parent pointers on child e-classes for upward congruence closure.
        for &c in &node.children {
            if let Some(cls) = self.classes.get_mut(&c) {
                cls.parents.push((node.clone(), id));
            }
        }

        self.hashcons.insert(node.clone(), id);
        let mut class_nodes = Vec::with_capacity(2);
        class_nodes.push(node.clone());
        self.classes.insert(
            id,
            EClass {
                id,
                nodes: class_nodes,
                data,
                parents: Vec::new(),
            },
        );

        // If constant-folding produced a constant for a non-Const node, union with Const!
        if node.op != Op::Const {
            if let Some(cval) = data.constant {
                let cid = self.add(ENode::constant(cval));
                self.union(id, cid);
                return self.find_mut(id);
            }
        }
        id
    }

    pub fn add_expr(&mut self, expr: &RecExpr) -> Id {
        let mut ids: Vec<Id> = Vec::with_capacity(expr.nodes.len());
        for node in &expr.nodes {
            let mut mapped = node.clone();
            for c in mapped.children.iter_mut() {
                *c = ids[c.index()];
            }
            let id = self.add(mapped);
            ids.push(id);
        }
        *ids.last().expect("non-empty expr")
    }

    /// Unions two e-classes and records the merged e-class on the congruence worklist.
    pub fn union(&mut self, id1: Id, id2: Id) -> bool {
        let (leader, absorbed) = self.unionfind.union(id1, id2);
        if leader == absorbed {
            return false;
        }
        self.total_unions += 1;

        let absorbed_cls = self.classes.remove(&absorbed).expect("absorbed e-class");
        let leader_cls = self.classes.get_mut(&leader).expect("leader e-class");

        let (merged_data, changed_leader) = leader_cls.data.merge(absorbed_cls.data);
        let changed_absorbed = merged_data != absorbed_cls.data;
        leader_cls.data = merged_data;

        if changed_leader {
            self.analysis_pending
                .extend(leader_cls.parents.iter().cloned());
        }
        if changed_absorbed {
            self.analysis_pending
                .extend(absorbed_cls.parents.iter().cloned());
        }

        leader_cls.nodes.extend(absorbed_cls.nodes);
        leader_cls.parents.extend(absorbed_cls.parents);
        self.worklist.push(leader);

        if let Some(cval) = merged_data.constant {
            let cnode = ENode::constant(cval);
            if !self.hashcons.contains_key(&cnode) {
                let cid = self.add(cnode);
                self.union(leader, cid);
            } else {
                let cid = self.hashcons[&cnode];
                if self.find(cid) != self.find(leader) {
                    self.union(leader, cid);
                }
            }
        }
        true
    }

    /// Deferred upward congruence-closure and analysis propagation (egg's `rebuild`).
    pub fn rebuild(&mut self) -> usize {
        self.total_rebuilds += 1;
        let mut repaired = 0usize;

        while !self.worklist.is_empty() || !self.analysis_pending.is_empty() {
            // 1. Canonicalize & deduplicate worklist
            let mut todo = core::mem::take(&mut self.worklist);
            for id in todo.iter_mut() {
                *id = self.find_mut(*id);
            }
            todo.sort_unstable();
            todo.dedup();
            repaired += todo.len();

            for id in todo {
                self.repair(id);
            }

            // 2. Propagate abstract interpretation (known bits / constant folding) upward
            let pending = core::mem::take(&mut self.analysis_pending);
            for (mut pnode, pid) in pending {
                let canon_pid = self.find_mut(pid);
                self.canonicalize(&mut pnode);
                let mut child_data = [BitData::UNKNOWN; 3];
                let mut ok = true;
                for (i, &c) in pnode.children.iter().enumerate() {
                    if let Some(cls) = self.classes.get(&c) {
                        child_data[i] = cls.data;
                    } else {
                        ok = false;
                        break;
                    }
                }
                if !ok {
                    continue;
                }
                let new_data = BitData::transfer(&pnode, &child_data[..pnode.children.len()]);
                let maybe_const = if let Some(cls) = self.classes.get_mut(&canon_pid) {
                    let (merged, changed) = cls.data.merge(new_data);
                    if changed {
                        cls.data = merged;
                        self.analysis_pending.extend(cls.parents.iter().cloned());
                        merged.constant
                    } else {
                        None
                    }
                } else {
                    None
                };
                if let Some(cval) = maybe_const {
                    let cid = self.add(ENode::constant(cval));
                    self.union(canon_pid, cid);
                }
            }
        }

        // Canonicalize and deduplicate all e-class node lists for deterministic matching & extraction.
        let mut class_ids: Vec<Id> = self.classes.keys().copied().collect();
        class_ids.sort_unstable();
        for cid in class_ids {
            let mut nodes = core::mem::take(&mut self.classes.get_mut(&cid).unwrap().nodes);
            for n in nodes.iter_mut() {
                self.canonicalize(n);
            }
            nodes.sort_unstable();
            nodes.dedup();
            self.classes.get_mut(&cid).unwrap().nodes = nodes;
        }
        repaired
    }

    fn repair(&mut self, id: Id) {
        let parents = match self.classes.get_mut(&id) {
            Some(cls) => core::mem::take(&mut cls.parents),
            None => return,
        };

        // Remove stale hashcons entries and re-insert canonicalized parent e-nodes.
        for (mut pnode, pid) in parents.iter().cloned() {
            self.hashcons.remove(&pnode);
            self.canonicalize(&mut pnode);
            let canon_pid = self.find_mut(pid);
            if let Some(&existing) = self.hashcons.get(&pnode) {
                self.union(existing, canon_pid);
            }
            let final_pid = self.find_mut(canon_pid);
            self.hashcons.insert(pnode, final_pid);
        }

        // Rebuild deduplicated canonical parent map & detect upward congruences.
        let mut new_parents: FxHashMap<ENode, Id> = FxHashMap::default();
        for (mut pnode, pid) in parents {
            self.canonicalize(&mut pnode);
            let canon_pid = self.find_mut(pid);
            if let Some(&prev_pid) = new_parents.get(&pnode) {
                let prev_canon = self.find_mut(prev_pid);
                if prev_canon != canon_pid {
                    self.union(prev_canon, canon_pid);
                }
            }
            new_parents.insert(pnode, self.find_mut(canon_pid));
        }

        let canon_id = self.find_mut(id);
        if let Some(cls) = self.classes.get_mut(&canon_id) {
            let mut dedup: FxHashSet<(ENode, Id)> = FxHashSet::default();
            for (n, p) in cls.parents.drain(..) {
                dedup.insert((n, self.unionfind.find(p)));
            }
            for (n, p) in new_parents {
                dedup.insert((n, self.unionfind.find(p)));
            }
            cls.parents.extend(dedup);
        }
    }

    /// Returns deterministically sorted canonical e-class IDs.
    pub fn sorted_class_ids(&self) -> Vec<Id> {
        let mut ids: Vec<Id> = self.classes.keys().copied().collect();
        ids.sort_unstable();
        ids
    }
}
