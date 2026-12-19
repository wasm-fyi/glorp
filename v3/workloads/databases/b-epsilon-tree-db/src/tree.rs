//! Bε-Tree Storage Engine with Cascading Heaviest-Child Flush & Page Checksums.

use std::collections::BTreeMap;

use crate::message::{sort_and_compact_batch, Message, MsgOp};
use crate::node::{
    fold_pending, BeNode, InternalNode, LeafNode, PageId, BUF_CAP, LEAF_CAP, MAX_PIVOTS,
};
use crate::simd_ops::{find_child_slot_simd, page_digest_relaxed_simd};
use xxhash_rust::xxh3::xxh3_64;

pub struct TreeStats {
    pub flushes: u64,
    pub cascades: u64,
    pub splits: u64,
    pub internal_nodes: u64,
    pub leaf_nodes: u64,
    pub total_entries: u64,
    pub buffered_msgs: u64,
    pub page_crc_xor: u32,
    pub page_xxh3_xor: u64,
    pub simd_digest_xor: u32,
}

pub struct BeTree {
    pages: Vec<Option<BeNode>>,
    root: PageId,
    next_seq: u64,
    pub flushes: u64,
    pub cascades: u64,
    pub splits: u64,
}

impl BeTree {
    pub fn new() -> Self {
        let leaf = LeafNode::new(0x1000_0000_0000_0000u64, Vec::new());
        Self {
            pages: vec![Some(BeNode::Leaf(leaf))],
            root: 0x1000_0000_0000_0000u64,
            next_seq: 1,
            flushes: 0,
            cascades: 0,
            splits: 0,
        }
    }

    #[inline]
    fn idx(id: PageId) -> usize {
        (id & 0x0FFF_FFFF_FFFF_FFFFu64) as usize
    }

    fn alloc_page(&mut self, node: BeNode) -> PageId {
        let id = 0x1000_0000_0000_0000u64 | (self.pages.len() as u64);
        match node {
            BeNode::Internal(mut n) => {
                n.page_id = id;
                self.pages.push(Some(BeNode::Internal(n)));
            }
            BeNode::Leaf(mut l) => {
                l.page_id = id;
                self.pages.push(Some(BeNode::Leaf(l)));
            }
        }
        id
    }

    pub fn put(&mut self, key: u64, val: i64) {
        self.write_msg(key, MsgOp::Put(val));
    }

    pub fn upsert_add(&mut self, key: u64, delta: i64) {
        self.write_msg(key, MsgOp::UpsertAdd(delta));
    }

    pub fn delete(&mut self, key: u64) {
        self.write_msg(key, MsgOp::Delete);
    }

    fn write_msg(&mut self, key: u64, op: MsgOp) {
        let seq = self.next_seq;
        self.next_seq += 1;
        let msg = Message { key, seq, op };

        let r_idx = Self::idx(self.root);
        let is_leaf = matches!(self.pages[r_idx], Some(BeNode::Leaf(_)));
        if is_leaf {
            if let Some(BeNode::Leaf(ref mut leaf)) = self.pages[r_idx] {
                leaf.apply_batch(&[msg]);
            }
            let splits = self.maybe_split_leaf(self.root);
            if !splits.is_empty() {
                self.install_new_root(self.root, splits);
            }
            return;
        }

        let need_flush = if let Some(BeNode::Internal(ref mut root_node)) = self.pages[r_idx] {
            let slot = find_child_slot_simd(&root_node.pivots, key);
            root_node.push_msg(slot, msg);
            root_node.total_buffered >= BUF_CAP
        } else {
            false
        };

        if need_flush {
            let splits = self.flush_internal(self.root, false);
            if !splits.is_empty() {
                self.install_new_root(self.root, splits);
            }
        }
    }

    fn install_new_root(&mut self, left_id: PageId, splits: Vec<(u64, PageId)>) {
        let mut pivots = Vec::with_capacity(splits.len());
        let mut children = Vec::with_capacity(splits.len() + 1);
        children.push(left_id);
        for (p, cid) in splits {
            pivots.push(p);
            children.push(cid);
        }
        let new_root = InternalNode::new(0, pivots, children);
        self.root = self.alloc_page(BeNode::Internal(new_root));
        self.splits += 1;
    }

    fn maybe_split_leaf(&mut self, leaf_id: PageId) -> Vec<(u64, PageId)> {
        let l_idx = Self::idx(leaf_id);
        let len = match self.pages[l_idx] {
            Some(BeNode::Leaf(ref l)) => l.entries.len(),
            _ => return Vec::new(),
        };
        if len <= LEAF_CAP {
            return Vec::new();
        }
        let mut all = match self.pages[l_idx] {
            Some(BeNode::Leaf(ref mut l)) => core::mem::take(&mut l.entries),
            _ => return Vec::new(),
        };
        let chunk_sz = (LEAF_CAP / 2).max(4);
        let mut chunks: Vec<Vec<(u64, i64)>> = Vec::new();
        let mut pos = 0usize;
        while pos < all.len() {
            let rem = all.len() - pos;
            let take = if rem <= LEAF_CAP { rem } else { chunk_sz };
            chunks.push(all[pos..pos + take].to_vec());
            pos += take;
        }
        all.clear();

        if let Some(BeNode::Leaf(ref mut l)) = self.pages[l_idx] {
            l.entries = core::mem::take(&mut chunks[0]);
        }
        let mut splits = Vec::with_capacity(chunks.len() - 1);
        for c in chunks.into_iter().skip(1) {
            let pivot = c[0].0;
            let rid = self.alloc_page(BeNode::Leaf(LeafNode::new(0, c)));
            self.splits += 1;
            splits.push((pivot, rid));
        }
        splits
    }

    fn maybe_split_internal(&mut self, node_id: PageId) -> Vec<(u64, PageId)> {
        let n_idx = Self::idx(node_id);
        let p_len = match self.pages[n_idx] {
            Some(BeNode::Internal(ref n)) => n.pivots.len(),
            _ => return Vec::new(),
        };
        if p_len <= MAX_PIVOTS {
            return Vec::new();
        }

        let mut node = match self.pages[n_idx].take() {
            Some(BeNode::Internal(n)) => n,
            other => {
                self.pages[n_idx] = other;
                return Vec::new();
            }
        };

        let mid = node.pivots.len() / 2;
        let up_pivot = node.pivots[mid];

        let right_pivots = node.pivots.split_off(mid + 1);
        node.pivots.pop(); // remove up_pivot
        let right_children = node.children.split_off(mid + 1);
        let right_bufs = node.child_bufs.split_off(mid + 1);

        node.total_buffered = node.child_bufs.iter().map(|b| b.len()).sum();
        let right_total = right_bufs.iter().map(|b| b.len()).sum();

        let right_node = InternalNode {
            page_id: 0,
            pivots: right_pivots,
            children: right_children,
            child_bufs: right_bufs,
            total_buffered: right_total,
        };
        self.pages[n_idx] = Some(BeNode::Internal(node));
        let rid = self.alloc_page(BeNode::Internal(right_node));
        self.splits += 1;

        let mut out = vec![(up_pivot, rid)];
        // In case an extreme cascade added > MAX_PIVOTS*2 pivots, split recursively
        let r_more = self.maybe_split_internal(rid);
        let l_more = self.maybe_split_internal(node_id);
        if !l_more.is_empty() || !r_more.is_empty() {
            let mut combined = l_more;
            combined.append(&mut out);
            combined.extend(r_more);
            return combined;
        }
        out
    }

    fn flush_internal(&mut self, node_id: PageId, is_cascade: bool) -> Vec<(u64, PageId)> {
        self.flushes += 1;
        if is_cascade {
            self.cascades += 1;
        }

        let n_idx = Self::idx(node_id);
        let (slot, child_id, mut batch) = match self.pages[n_idx] {
            Some(BeNode::Internal(ref mut n)) => {
                let s = n.heaviest_slot();
                let b = core::mem::take(&mut n.child_bufs[s]);
                n.total_buffered -= b.len();
                (s, n.children[s], b)
            }
            _ => return Vec::new(),
        };

        sort_and_compact_batch(&mut batch);

        let c_idx = Self::idx(child_id);
        let child_is_leaf = matches!(self.pages[c_idx], Some(BeNode::Leaf(_)));

        let child_splits = if child_is_leaf {
            if let Some(BeNode::Leaf(ref mut leaf)) = self.pages[c_idx] {
                leaf.apply_batch(&batch);
            }
            self.maybe_split_leaf(child_id)
        } else {
            let need_cascade = if let Some(BeNode::Internal(ref mut cnode)) = self.pages[c_idx] {
                for m in batch {
                    let cslot = find_child_slot_simd(&cnode.pivots, m.key);
                    cnode.push_msg(cslot, m);
                }
                cnode.total_buffered >= BUF_CAP
            } else {
                false
            };
            if need_cascade {
                self.flush_internal(child_id, true)
            } else {
                Vec::new()
            }
        };

        if !child_splits.is_empty() {
            if let Some(BeNode::Internal(ref mut n)) = self.pages[n_idx] {
                for (offset, (piv, cid)) in child_splits.into_iter().enumerate() {
                    n.pivots.insert(slot + offset, piv);
                    n.children.insert(slot + 1 + offset, cid);
                    n.child_bufs.insert(slot + 1 + offset, Vec::new());
                }
            }
        }

        self.maybe_split_internal(node_id)
    }

    pub fn get(&self, key: u64) -> Option<i64> {
        // Collect buffered ops from root -> leaf (newest first)
        let mut pending_top_down: Vec<MsgOp> = Vec::new();
        let mut cur = self.root;
        loop {
            let idx = Self::idx(cur);
            match self.pages[idx].as_ref()? {
                BeNode::Leaf(leaf) => {
                    let base = leaf.get(key);
                    pending_top_down.reverse();
                    return fold_pending(base, &pending_top_down);
                }
                BeNode::Internal(node) => {
                    let slot = find_child_slot_simd(&node.pivots, key);
                    for m in &node.child_bufs[slot] {
                        if m.key == key {
                            pending_top_down.push(m.op);
                        }
                    }
                    // Buffer msgs within a single node are appended chronologically (oldest -> newest),
                    // whereas across levels top-most is newest. Reverse per-node or push in reverse!
                    // Fix: push this node's matches in reverse so overall reverse() yields oldest -> newest!
                    let match_cnt = node.child_bufs[slot]
                        .iter()
                        .filter(|m| m.key == key)
                        .count();
                    let len = pending_top_down.len();
                    pending_top_down[len - match_cnt..len].reverse();
                    cur = node.children[slot];
                }
            }
        }
    }

    pub fn range_scan(&self, lo: u64, hi: u64) -> Vec<(u64, i64)> {
        let mut state: BTreeMap<u64, i64> = BTreeMap::new();
        let mut msgs: Vec<Message> = Vec::new();
        self.collect_range(self.root, lo, hi, &mut state, &mut msgs);
        msgs.sort_unstable_by(|a, b| a.key.cmp(&b.key).then_with(|| a.seq.cmp(&b.seq)));
        for m in msgs {
            let cur = state.get(&m.key).copied();
            match crate::message::apply_to_base(cur, m.op) {
                Some(v) => {
                    state.insert(m.key, v);
                }
                None => {
                    state.remove(&m.key);
                }
            }
        }
        state.into_iter().collect()
    }

    fn collect_range(
        &self,
        node_id: PageId,
        lo: u64,
        hi: u64,
        base_out: &mut BTreeMap<u64, i64>,
        msgs_out: &mut Vec<Message>,
    ) {
        let idx = Self::idx(node_id);
        match self.pages[idx].as_ref() {
            Some(BeNode::Leaf(leaf)) => {
                for &(k, v) in &leaf.entries {
                    if k >= lo && k <= hi {
                        base_out.insert(k, v);
                    }
                }
            }
            Some(BeNode::Internal(node)) => {
                let start_slot = find_child_slot_simd(&node.pivots, lo);
                let end_slot = find_child_slot_simd(&node.pivots, hi);
                for slot in start_slot..=end_slot {
                    for &m in &node.child_bufs[slot] {
                        if m.key >= lo && m.key <= hi {
                            msgs_out.push(m);
                        }
                    }
                    self.collect_range(node.children[slot], lo, hi, base_out, msgs_out);
                }
            }
            None => {}
        }
    }

    /// Serialize every page and compute CRC32 + XXH3-64 + Relaxed-SIMD digests.
    pub fn collect_stats(&self) -> TreeStats {
        let mut st = TreeStats {
            flushes: self.flushes,
            cascades: self.cascades,
            splits: self.splits,
            internal_nodes: 0,
            leaf_nodes: 0,
            total_entries: 0,
            buffered_msgs: 0,
            page_crc_xor: 0,
            page_xxh3_xor: 0,
            simd_digest_xor: 0,
        };
        let mut buf = Vec::with_capacity(512);
        for opt in &self.pages {
            let Some(node) = opt.as_ref() else { continue };
            buf.clear();
            match node {
                BeNode::Internal(n) => {
                    st.internal_nodes += 1;
                    st.buffered_msgs += n.total_buffered as u64;
                    buf.extend_from_slice(&n.page_id.to_le_bytes());
                    for &p in &n.pivots {
                        buf.extend_from_slice(&p.to_le_bytes());
                    }
                    for &c in &n.children {
                        buf.extend_from_slice(&c.to_le_bytes());
                    }
                    for cb in &n.child_bufs {
                        for m in cb {
                            buf.extend_from_slice(&m.key.to_le_bytes());
                            buf.extend_from_slice(&m.seq.to_le_bytes());
                        }
                    }
                }
                BeNode::Leaf(l) => {
                    st.leaf_nodes += 1;
                    st.total_entries += l.entries.len() as u64;
                    buf.extend_from_slice(&l.page_id.to_le_bytes());
                    for &(k, v) in &l.entries {
                        buf.extend_from_slice(&k.to_le_bytes());
                        buf.extend_from_slice(&v.to_le_bytes());
                    }
                }
            }
            st.page_crc_xor ^= crc32fast::hash(&buf);
            st.page_xxh3_xor ^= xxh3_64(&buf);
            st.simd_digest_xor ^= page_digest_relaxed_simd(&buf);
        }
        st
    }
}
