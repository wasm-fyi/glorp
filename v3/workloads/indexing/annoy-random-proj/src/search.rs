use ordered_float::OrderedFloat;
use std::collections::BinaryHeap;

use crate::forest::AnnoyForest;
use crate::mem64::{self, DIM, QUERY_SLOT};

#[derive(Copy, Clone, Eq, PartialEq)]
struct QueueEntry {
    priority: OrderedFloat<f32>, // higher priority popped first
    node_id: i64,
}

impl Ord for QueueEntry {
    fn cmp(&self, other: &Self) -> core::cmp::Ordering {
        self.priority
            .cmp(&other.priority)
            .then_with(|| other.node_id.cmp(&self.node_id))
    }
}

impl PartialOrd for QueueEntry {
    fn partial_cmp(&self, other: &Self) -> Option<core::cmp::Ordering> {
        Some(self.cmp(other))
    }
}

#[derive(Copy, Clone, Debug)]
pub struct KnnHit {
    pub id: u32,
    pub dist_sq: f32,
}

pub struct SearchScratch {
    visited_epoch: Vec<u32>,
    epoch: u32,
}

impl SearchScratch {
    pub fn new(num_vecs: usize) -> Self {
        Self {
            visited_epoch: vec![0u32; num_vecs],
            epoch: 1,
        }
    }

    pub fn query_knn(
        &mut self,
        forest: &AnnoyForest,
        query: &[f32; DIM],
        k: usize,
        search_k: usize,
    ) -> (Vec<KnnHit>, usize) {
        self.epoch = self.epoch.wrapping_add(1);
        if self.epoch == 0 {
            self.visited_epoch.fill(0);
            self.epoch = 1;
        }
        let cur_epoch = self.epoch;

        // Write query vector once into memory64 scratch slot for SIMD64 distance/projection
        mem64::write_slot(QUERY_SLOT, query);

        let mut pq = BinaryHeap::with_capacity(64);
        for &root in &forest.roots {
            pq.push(QueueEntry {
                priority: OrderedFloat(f32::INFINITY),
                node_id: root,
            });
        }

        let mut candidates: Vec<u32> = Vec::with_capacity(search_k + 32);

        while candidates.len() < search_k {
            let entry = match pq.pop() {
                Some(e) => e,
                None => break,
            };

            let mut cur = entry.node_id;
            loop {
                if mem64::node_is_leaf(cur) {
                    let (leaf_off, leaf_len) = mem64::node_leaf_slice(cur);
                    for i in 0..leaf_len {
                        let vid = mem64::get_leaf_item(leaf_off, i);
                        if self.visited_epoch[vid as usize] != cur_epoch {
                            self.visited_epoch[vid as usize] = cur_epoch;
                            candidates.push(vid);
                        }
                    }
                    break;
                }

                let (left, right, hp_slot, bias) = mem64::node_children(cur);
                let margin = mem64::dot_slots(hp_slot, QUERY_SLOT) + bias;
                if margin <= 0.0 {
                    // Primary side is left; push right with priority = min(parent_prio, margin)
                    // Notice margin <= 0, so closer to hyperplane (margin near 0) => higher priority!
                    let alt_prio = entry.priority.0.min(margin);
                    pq.push(QueueEntry {
                        priority: OrderedFloat(alt_prio),
                        node_id: right,
                    });
                    cur = left;
                } else {
                    let alt_prio = entry.priority.0.min(-margin);
                    pq.push(QueueEntry {
                        priority: OrderedFloat(alt_prio),
                        node_id: left,
                    });
                    cur = right;
                }
            }
        }

        let mut scored: Vec<KnnHit> = candidates
            .iter()
            .map(|&vid| KnnHit {
                id: vid,
                dist_sq: mem64::sqdist_slots(vid as i32, QUERY_SLOT),
            })
            .collect();

        if scored.len() > k {
            scored.select_nth_unstable_by(k, |a, b| a.dist_sq.total_cmp(&b.dist_sq));
            scored.truncate(k);
        }
        scored.sort_by(|a, b| a.dist_sq.total_cmp(&b.dist_sq));
        (scored, candidates.len())
    }
}
