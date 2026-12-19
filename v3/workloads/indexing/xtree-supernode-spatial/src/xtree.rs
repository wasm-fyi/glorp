use std::cmp::Ordering;
use std::collections::BinaryHeap;
use smallvec::SmallVec;

use crate::mbr::{Mbr16, DIM};
use crate::split::{decide_xtree_split, SplitDecision};

pub const BASE_CAP: usize = 8;
pub const MIN_FILL: usize = 3;
pub const MAX_SUPER_MULT: usize = 5;

#[derive(Clone)]
pub struct LeafEntry {
    pub mbr: Mbr16,
    pub id: u32,
}

#[derive(Clone)]
pub struct DirEntry {
    pub mbr: Mbr16,
    pub child: usize,
    pub split_history: u32,
}

pub enum XNode {
    Leaf {
        entries: SmallVec<[LeafEntry; 12]>,
    },
    Dir {
        entries: Vec<DirEntry>,
        super_mult: usize,
    },
}

pub struct XTree {
    pub nodes: Vec<XNode>,
    pub root: usize,
    pub supernode_expansions: u32,
    pub topo_splits: u32,
    pub regular_splits: u32,
}

enum InsertOutcome {
    Done(Mbr16),
    Split {
        left_mbr: Mbr16,
        right_mbr: Mbr16,
        right_node: usize,
        split_dim: usize,
    },
}

impl XTree {
    pub fn new() -> Self {
        let root_node = XNode::Leaf {
            entries: SmallVec::new(),
        };
        Self {
            nodes: vec![root_node],
            root: 0,
            supernode_expansions: 0,
            topo_splits: 0,
            regular_splits: 0,
        }
    }

    fn compute_node_mbr(&self, idx: usize) -> Mbr16 {
        let mut acc = Mbr16::empty();
        match &self.nodes[idx] {
            XNode::Leaf { entries } => {
                for e in entries {
                    acc.union_in_place(&e.mbr);
                }
            }
            XNode::Dir { entries, .. } => {
                for e in entries {
                    acc.union_in_place(&e.mbr);
                }
            }
        }
        acc
    }

    pub fn insert(&mut self, mbr: Mbr16, id: u32) {
        let root_idx = self.root;
        match self.insert_rec(root_idx, mbr, id) {
            InsertOutcome::Done(_) => {}
            InsertOutcome::Split {
                left_mbr,
                right_mbr,
                right_node,
                split_dim,
            } => {
                let hist = 1u32 << (split_dim & 31);
                let new_root = XNode::Dir {
                    entries: vec![
                        DirEntry {
                            mbr: left_mbr,
                            child: root_idx,
                            split_history: hist,
                        },
                        DirEntry {
                            mbr: right_mbr,
                            child: right_node,
                            split_history: hist,
                        },
                    ],
                    super_mult: 1,
                };
                self.root = self.nodes.len();
                self.nodes.push(new_root);
            }
        }
    }

    fn choose_subtree(entries: &[DirEntry], mbr: &Mbr16) -> usize {
        let mut best_idx = 0;
        let mut best_ov_enl = f64::INFINITY;
        let mut best_vol_enl = f64::INFINITY;
        let mut best_vol = f64::INFINITY;

        for (i, e) in entries.iter().enumerate() {
            let expanded = e.mbr.union(mbr);
            let old_vol = e.mbr.volume();
            let new_vol = expanded.volume();
            let vol_enl = new_vol - old_vol;

            let mut old_ov = 0.0;
            let mut new_ov = 0.0;
            for (j, other) in entries.iter().enumerate() {
                if j == i {
                    continue;
                }
                old_ov += e.mbr.overlap_volume(&other.mbr);
                new_ov += expanded.overlap_volume(&other.mbr);
            }
            let ov_enl = new_ov - old_ov;

            if ov_enl < best_ov_enl - 1e-12
                || ((ov_enl - best_ov_enl).abs() <= 1e-12
                    && (vol_enl < best_vol_enl - 1e-12
                        || ((vol_enl - best_vol_enl).abs() <= 1e-12 && new_vol < best_vol)))
            {
                best_idx = i;
                best_ov_enl = ov_enl;
                best_vol_enl = vol_enl;
                best_vol = new_vol;
            }
        }
        best_idx
    }

    fn insert_rec(&mut self, node_idx: usize, mbr: Mbr16, id: u32) -> InsertOutcome {
        let is_leaf = matches!(self.nodes[node_idx], XNode::Leaf { .. });
        if is_leaf {
            if let XNode::Leaf { entries } = &mut self.nodes[node_idx] {
                entries.push(LeafEntry { mbr, id });
                if entries.len() <= BASE_CAP {
                    return InsertOutcome::Done(self.compute_node_mbr(node_idx));
                }
            }
            return self.split_leaf(node_idx);
        }

        let chosen = if let XNode::Dir { entries, .. } = &self.nodes[node_idx] {
            Self::choose_subtree(entries, &mbr)
        } else {
            0
        };
        let child_idx = if let XNode::Dir { entries, .. } = &self.nodes[node_idx] {
            entries[chosen].child
        } else {
            0
        };

        match self.insert_rec(child_idx, mbr, id) {
            InsertOutcome::Done(updated_mbr) => {
                if let XNode::Dir { entries, .. } = &mut self.nodes[node_idx] {
                    entries[chosen].mbr = updated_mbr;
                }
                InsertOutcome::Done(self.compute_node_mbr(node_idx))
            }
            InsertOutcome::Split {
                left_mbr,
                right_mbr,
                right_node,
                split_dim,
            } => {
                let cap_exceeded = if let XNode::Dir { entries, super_mult } = &mut self.nodes[node_idx] {
                    entries[chosen].mbr = left_mbr;
                    entries[chosen].split_history |= 1u32 << (split_dim & 31);
                    entries.push(DirEntry {
                        mbr: right_mbr,
                        child: right_node,
                        split_history: entries[chosen].split_history,
                    });
                    entries.len() > BASE_CAP * (*super_mult)
                } else {
                    false
                };

                if !cap_exceeded {
                    return InsertOutcome::Done(self.compute_node_mbr(node_idx));
                }
                self.split_or_expand_dir(node_idx)
            }
        }
    }

    fn split_leaf(&mut self, node_idx: usize) -> InsertOutcome {
        let entries_owned = if let XNode::Leaf { entries } = &mut self.nodes[node_idx] {
            core::mem::take(entries)
        } else {
            SmallVec::new()
        };
        let mbrs: Vec<Mbr16> = entries_owned.iter().map(|e| e.mbr).collect();
        match decide_xtree_split(&mbrs, None, MIN_FILL, false) {
            SplitDecision::UseSplit {
                dim,
                left_indices,
                right_indices,
                topological,
            } => {
                if topological {
                    self.topo_splits += 1;
                } else {
                    self.regular_splits += 1;
                }
                let mut left_entries = SmallVec::new();
                let mut right_entries = SmallVec::new();
                for i in left_indices {
                    left_entries.push(entries_owned[i].clone());
                }
                for i in right_indices {
                    right_entries.push(entries_owned[i].clone());
                }
                self.nodes[node_idx] = XNode::Leaf { entries: left_entries };
                let right_idx = self.nodes.len();
                self.nodes.push(XNode::Leaf {
                    entries: right_entries,
                });
                InsertOutcome::Split {
                    left_mbr: self.compute_node_mbr(node_idx),
                    right_mbr: self.compute_node_mbr(right_idx),
                    right_node: right_idx,
                    split_dim: dim,
                }
            }
            SplitDecision::ExpandSupernode => {
                self.nodes[node_idx] = XNode::Leaf {
                    entries: entries_owned,
                };
                InsertOutcome::Done(self.compute_node_mbr(node_idx))
            }
        }
    }

    fn split_or_expand_dir(&mut self, node_idx: usize) -> InsertOutcome {
        let (entries_owned, cur_mult) = if let XNode::Dir { entries, super_mult } = &mut self.nodes[node_idx] {
            (core::mem::take(entries), *super_mult)
        } else {
            (Vec::new(), 1)
        };

        let mbrs: Vec<Mbr16> = entries_owned.iter().map(|e| e.mbr).collect();
        let masks: Vec<u32> = entries_owned.iter().map(|e| e.split_history).collect();
        let can_supernode = cur_mult < MAX_SUPER_MULT;

        match decide_xtree_split(&mbrs, Some(&masks), MIN_FILL, can_supernode) {
            SplitDecision::ExpandSupernode => {
                self.supernode_expansions += 1;
                self.nodes[node_idx] = XNode::Dir {
                    entries: entries_owned,
                    super_mult: cur_mult + 1,
                };
                InsertOutcome::Done(self.compute_node_mbr(node_idx))
            }
            SplitDecision::UseSplit {
                dim,
                left_indices,
                right_indices,
                topological,
            } => {
                if topological {
                    self.topo_splits += 1;
                } else {
                    self.regular_splits += 1;
                }
                let mut left_entries = Vec::with_capacity(left_indices.len());
                let mut right_entries = Vec::with_capacity(right_indices.len());
                for i in left_indices {
                    left_entries.push(entries_owned[i].clone());
                }
                for i in right_indices {
                    right_entries.push(entries_owned[i].clone());
                }
                self.nodes[node_idx] = XNode::Dir {
                    entries: left_entries,
                    super_mult: 1,
                };
                let right_idx = self.nodes.len();
                self.nodes.push(XNode::Dir {
                    entries: right_entries,
                    super_mult: 1,
                });
                InsertOutcome::Split {
                    left_mbr: self.compute_node_mbr(node_idx),
                    right_mbr: self.compute_node_mbr(right_idx),
                    right_node: right_idx,
                    split_dim: dim,
                }
            }
        }
    }

    pub fn range_query(&self, query: &Mbr16, out: &mut Vec<u32>) {
        self.range_rec(self.root, query, out);
    }

    fn range_rec(&self, idx: usize, query: &Mbr16, out: &mut Vec<u32>) {
        match &self.nodes[idx] {
            XNode::Leaf { entries } => {
                for e in entries {
                    if e.mbr.intersects(query) {
                        out.push(e.id);
                    }
                }
            }
            XNode::Dir { entries, .. } => {
                // Linear SIMD MBR scan across regular & supernode directory entries
                for e in entries {
                    if e.mbr.intersects(query) {
                        self.range_rec(e.child, query, out);
                    }
                }
            }
        }
    }

    pub fn knn_query(&self, q: &[f32; DIM], k: usize) -> Vec<(u32, f32)> {
        #[derive(Clone, Copy)]
        struct QueueItem {
            dist_sq: f32,
            is_leaf_item: bool,
            node_or_id: u32,
        }
        impl PartialEq for QueueItem {
            fn eq(&self, other: &Self) -> bool {
                self.dist_sq == other.dist_sq
                    && self.is_leaf_item == other.is_leaf_item
                    && self.node_or_id == other.node_or_id
            }
        }
        impl Eq for QueueItem {}
        impl Ord for QueueItem {
            fn cmp(&self, other: &Self) -> Ordering {
                // Min-heap via reversed comparison
                other
                    .dist_sq
                    .total_cmp(&self.dist_sq)
                    .then_with(|| other.node_or_id.cmp(&self.node_or_id))
            }
        }
        impl PartialOrd for QueueItem {
            fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
                Some(self.cmp(other))
            }
        }

        let mut pq = BinaryHeap::new();
        pq.push(QueueItem {
            dist_sq: 0.0,
            is_leaf_item: false,
            node_or_id: self.root as u32,
        });

        let mut res = Vec::with_capacity(k);
        while let Some(cur) = pq.pop() {
            if cur.is_leaf_item {
                res.push((cur.node_or_id, cur.dist_sq));
                if res.len() == k {
                    break;
                }
            } else {
                match &self.nodes[cur.node_or_id as usize] {
                    XNode::Leaf { entries } => {
                        for e in entries {
                            let d = e.mbr.mindist_sq(q);
                            pq.push(QueueItem {
                                dist_sq: d,
                                is_leaf_item: true,
                                node_or_id: e.id,
                            });
                        }
                    }
                    XNode::Dir { entries, .. } => {
                        for e in entries {
                            let d = e.mbr.mindist_sq(q);
                            pq.push(QueueItem {
                                dist_sq: d,
                                is_leaf_item: false,
                                node_or_id: e.child as u32,
                            });
                        }
                    }
                }
            }
        }
        res
    }
}
