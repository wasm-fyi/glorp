//! 64-bit paged Bε-Tree node definitions (internal nodes with child buffers + leaf nodes).

use crate::message::{apply_to_base, Message, MsgOp};

pub const MAX_PIVOTS: usize = 7; // Up to 8 children per internal node
pub const BUF_CAP: usize = 24; // Flush heaviest child buffer when total buffered messages >= 24
pub const LEAF_CAP: usize = 24; // Split leaf when entries > 24

pub type PageId = u64;

pub struct InternalNode {
    pub page_id: PageId,
    pub pivots: Vec<u64>,
    pub children: Vec<PageId>,
    pub child_bufs: Vec<Vec<Message>>,
    pub total_buffered: usize,
}

pub struct LeafNode {
    pub page_id: PageId,
    pub entries: Vec<(u64, i64)>,
}

pub enum BeNode {
    Internal(InternalNode),
    Leaf(LeafNode),
}

impl InternalNode {
    pub fn new(page_id: PageId, pivots: Vec<u64>, children: Vec<PageId>) -> Self {
        let n = children.len();
        let mut child_bufs = Vec::with_capacity(n);
        for _ in 0..n {
            child_bufs.push(Vec::new());
        }
        Self {
            page_id,
            pivots,
            children,
            child_bufs,
            total_buffered: 0,
        }
    }

    pub fn push_msg(&mut self, slot: usize, msg: Message) {
        self.child_bufs[slot].push(msg);
        self.total_buffered += 1;
    }

    pub fn heaviest_slot(&self) -> usize {
        let mut best_i = 0usize;
        let mut best_len = 0usize;
        for (i, b) in self.child_bufs.iter().enumerate() {
            if b.len() > best_len {
                best_len = b.len();
                best_i = i;
            }
        }
        best_i
    }
}

impl LeafNode {
    pub fn new(page_id: PageId, entries: Vec<(u64, i64)>) -> Self {
        Self { page_id, entries }
    }

    pub fn get(&self, key: u64) -> Option<i64> {
        match self.entries.binary_search_by_key(&key, |&(k, _)| k) {
            Ok(idx) => Some(self.entries[idx].1),
            Err(_) => None,
        }
    }

    /// Merge a sorted, compacted message batch into this leaf's sorted entries.
    pub fn apply_batch(&mut self, batch: &[Message]) {
        if batch.is_empty() {
            return;
        }
        let mut out = Vec::with_capacity(self.entries.len() + batch.len());
        let mut i = 0usize;
        let mut j = 0usize;
        while i < self.entries.len() && j < batch.len() {
            let (ek, ev) = self.entries[i];
            let m = batch[j];
            if ek < m.key {
                out.push((ek, ev));
                i += 1;
            } else if m.key < ek {
                if let Some(nv) = apply_to_base(None, m.op) {
                    out.push((m.key, nv));
                }
                j += 1;
            } else {
                if let Some(nv) = apply_to_base(Some(ev), m.op) {
                    out.push((ek, nv));
                }
                i += 1;
                j += 1;
            }
        }
        while i < self.entries.len() {
            out.push(self.entries[i]);
            i += 1;
        }
        while j < batch.len() {
            let m = batch[j];
            if let Some(nv) = apply_to_base(None, m.op) {
                out.push((m.key, nv));
            }
            j += 1;
        }
        self.entries = out;
    }
}

/// Apply an ordered slice of pending operations (oldest -> newest) onto a leaf base value.
#[inline]
pub fn fold_pending(base: Option<i64>, ops: &[MsgOp]) -> Option<i64> {
    let mut cur = base;
    for &op in ops {
        cur = apply_to_base(cur, op);
    }
    cur
}
