use core::arch::wasm32::*;
use smallvec::SmallVec;
use std::cmp::Reverse;
use std::collections::BinaryHeap;

pub type Point = [u32; 4];

#[derive(Clone, Copy, Debug)]
enum Slot {
    Leaf(Point, u64),
    Sub(usize),
}

struct PhNode {
    infix: Point,
    bit_pos: u8,
    occ_mask: u16,
    children: SmallVec<[Slot; 4]>,
}

pub struct PhTree {
    root: Option<Slot>,
    nodes: Vec<PhNode>,
    free_nodes: Vec<usize>,
    len: usize,
}

#[inline]
fn hc_pos(p: Point, bit_pos: u8) -> u8 {
    let b0 = (p[0] >> bit_pos) & 1;
    let b1 = (p[1] >> bit_pos) & 1;
    let b2 = (p[2] >> bit_pos) & 1;
    let b3 = (p[3] >> bit_pos) & 1;
    (b0 | (b1 << 1) | (b2 << 2) | (b3 << 3)) as u8
}

#[inline]
fn lcp_diff_bit(a: Point, b: Point) -> Option<u8> {
    let va = u32x4(a[0], a[1], a[2], a[3]);
    let vb = u32x4(b[0], b[1], b[2], b[3]);
    let x = v128_xor(va, vb);
    let diff = u32x4_extract_lane::<0>(x)
        | u32x4_extract_lane::<1>(x)
        | u32x4_extract_lane::<2>(x)
        | u32x4_extract_lane::<3>(x);
    if diff == 0 {
        None
    } else {
        Some((31 - diff.leading_zeros()) as u8)
    }
}

#[inline]
fn prefix_matches_simd(p: Point, infix: Point, bit_pos: u8) -> bool {
    if bit_pos == 31 {
        return true;
    }
    let mask_val = !0u32 << (bit_pos + 1);
    let vp = u32x4(p[0], p[1], p[2], p[3]);
    let vi = u32x4(infix[0], infix[1], infix[2], infix[3]);
    let vm = u32x4_splat(mask_val);
    let diff = v128_and(v128_xor(vp, vi), vm);
    !v128_any_true(diff)
}

#[inline]
fn simd_box_overlaps(lo: Point, hi: Point, q_min: Point, q_max: Point) -> bool {
    let vlo = u32x4(lo[0], lo[1], lo[2], lo[3]);
    let vhi = u32x4(hi[0], hi[1], hi[2], hi[3]);
    let vqmin = u32x4(q_min[0], q_min[1], q_min[2], q_min[3]);
    let vqmax = u32x4(q_max[0], q_max[1], q_max[2], q_max[3]);
    let le = u32x4_le(vlo, vqmax);
    let ge = u32x4_ge(vhi, vqmin);
    u32x4_all_true(v128_and(le, ge))
}

#[inline]
fn simd_point_in_box(pt: Point, q_min: Point, q_max: Point) -> bool {
    let vpt = u32x4(pt[0], pt[1], pt[2], pt[3]);
    let vqmin = u32x4(q_min[0], q_min[1], q_min[2], q_min[3]);
    let vqmax = u32x4(q_max[0], q_max[1], q_max[2], q_max[3]);
    u32x4_all_true(v128_and(u32x4_ge(vpt, vqmin), u32x4_le(vpt, vqmax)))
}

#[inline]
fn node_bounds(infix: Point, bit_pos: u8) -> (Point, Point) {
    if bit_pos == 31 {
        return ([0; 4], [u32::MAX; 4]);
    }
    let low_mask = !0u32 >> (31 - bit_pos); // bits 0..=bit_pos are 1
    let above_mask = !low_mask;
    let lo = [
        infix[0] & above_mask,
        infix[1] & above_mask,
        infix[2] & above_mask,
        infix[3] & above_mask,
    ];
    let hi = [
        lo[0] | low_mask,
        lo[1] | low_mask,
        lo[2] | low_mask,
        lo[3] | low_mask,
    ];
    (lo, hi)
}

#[inline]
fn child_bounds(infix: Point, bit_pos: u8, hc: u8) -> (Point, Point) {
    let low_mask = if bit_pos == 0 { 0u32 } else { (1u32 << bit_pos) - 1u32 };
    let above_mask = if bit_pos == 31 { 0u32 } else { !0u32 << (bit_pos + 1) };
    let mut lo = [0u32; 4];
    let mut hi = [0u32; 4];
    for d in 0..4 {
        let bit = (((hc as u32) >> d) & 1u32) << bit_pos;
        lo[d] = (infix[d] & above_mask) | bit;
        hi[d] = lo[d] | low_mask;
    }
    (lo, hi)
}

#[inline]
pub fn dist_sq_point(a: Point, b: Point) -> u128 {
    let mut sum = 0u128;
    for d in 0..4 {
        let diff = a[d].abs_diff(b[d]) as u128;
        sum += diff * diff;
    }
    sum
}

#[inline]
fn dist_sq_box(center: Point, lo: Point, hi: Point) -> u128 {
    let mut sum = 0u128;
    for d in 0..4 {
        let diff = if center[d] < lo[d] {
            (lo[d] - center[d]) as u128
        } else if center[d] > hi[d] {
            (center[d] - hi[d]) as u128
        } else {
            0u128
        };
        sum += diff * diff;
    }
    sum
}

impl PhTree {
    pub fn new() -> Self {
        Self {
            root: None,
            nodes: Vec::with_capacity(512),
            free_nodes: Vec::new(),
            len: 0,
        }
    }

    pub fn len(&self) -> usize {
        self.len
    }

    pub fn node_count(&self) -> usize {
        self.nodes.len() - self.free_nodes.len()
    }

    fn alloc_node(&mut self, node: PhNode) -> usize {
        if let Some(idx) = self.free_nodes.pop() {
            self.nodes[idx] = node;
            idx
        } else {
            let idx = self.nodes.len();
            self.nodes.push(node);
            idx
        }
    }

    fn free_node(&mut self, idx: usize) {
        self.nodes[idx].children.clear();
        self.free_nodes.push(idx);
    }

    fn make_two_slot_node(&mut self, a_pt: Point, a_slot: Slot, b_pt: Point, b_slot: Slot, bit_pos: u8) -> usize {
        let hc_a = hc_pos(a_pt, bit_pos);
        let hc_b = hc_pos(b_pt, bit_pos);
        debug_assert!(hc_a != hc_b);
        let occ_mask = (1u16 << hc_a) | (1u16 << hc_b);
        let mut children = SmallVec::new();
        if hc_a < hc_b {
            children.push(a_slot);
            children.push(b_slot);
        } else {
            children.push(b_slot);
            children.push(a_slot);
        }
        self.alloc_node(PhNode {
            infix: a_pt,
            bit_pos,
            occ_mask,
            children,
        })
    }

    pub fn insert(&mut self, pt: Point, val: u64) -> Option<u64> {
        let Some(root_slot) = self.root else {
            self.root = Some(Slot::Leaf(pt, val));
            self.len += 1;
            return None;
        };

        let (new_slot, old_val) = self.insert_into_slot(root_slot, pt, val);
        self.root = Some(new_slot);
        if old_val.is_none() {
            self.len += 1;
        }
        old_val
    }

    fn insert_into_slot(&mut self, slot: Slot, pt: Point, val: u64) -> (Slot, Option<u64>) {
        match slot {
            Slot::Leaf(existing_pt, existing_val) => {
                match lcp_diff_bit(existing_pt, pt) {
                    None => (Slot::Leaf(pt, val), Some(existing_val)),
                    Some(diff_bit) => {
                        let node_idx = self.make_two_slot_node(
                            existing_pt,
                            Slot::Leaf(existing_pt, existing_val),
                            pt,
                            Slot::Leaf(pt, val),
                            diff_bit,
                        );
                        (Slot::Sub(node_idx), None)
                    }
                }
            }
            Slot::Sub(mut cur_idx) => {
                // Walk iteratively until we either split an infix, insert into empty quadrant, or hit a Leaf
                enum ParentLink {
                    Root,
                    Child(usize, usize),
                }
                let mut parent = ParentLink::Root;
                loop {
                    let bit_pos = self.nodes[cur_idx].bit_pos;
                    let infix = self.nodes[cur_idx].infix;

                    if !prefix_matches_simd(pt, infix, bit_pos) {
                        // Find highest differing bit (> bit_pos)
                        let above_mask = !0u32 << (bit_pos + 1);
                        let masked_pt = [
                            pt[0] & above_mask,
                            pt[1] & above_mask,
                            pt[2] & above_mask,
                            pt[3] & above_mask,
                        ];
                        let masked_inf = [
                            infix[0] & above_mask,
                            infix[1] & above_mask,
                            infix[2] & above_mask,
                            infix[3] & above_mask,
                        ];
                        let diff_bit = lcp_diff_bit(masked_pt, masked_inf).unwrap();
                        let new_parent = self.make_two_slot_node(
                            infix,
                            Slot::Sub(cur_idx),
                            pt,
                            Slot::Leaf(pt, val),
                            diff_bit,
                        );
                        return match parent {
                            ParentLink::Root => (Slot::Sub(new_parent), None),
                            ParentLink::Child(p_idx, s_idx) => {
                                self.nodes[p_idx].children[s_idx] = Slot::Sub(new_parent);
                                (slot, None)
                            }
                        };
                    }

                    let hc = hc_pos(pt, bit_pos);
                    let bit_mask = 1u16 << hc;
                    let occ = self.nodes[cur_idx].occ_mask;
                    let slot_idx = (occ & (bit_mask - 1)).count_ones() as usize;

                    if (occ & bit_mask) == 0 {
                        self.nodes[cur_idx].occ_mask = occ | bit_mask;
                        self.nodes[cur_idx].children.insert(slot_idx, Slot::Leaf(pt, val));
                        return (slot, None);
                    }

                    match self.nodes[cur_idx].children[slot_idx] {
                        Slot::Leaf(existing_pt, existing_val) => {
                            match lcp_diff_bit(existing_pt, pt) {
                                None => {
                                    self.nodes[cur_idx].children[slot_idx] = Slot::Leaf(pt, val);
                                    return (slot, Some(existing_val));
                                }
                                Some(diff_bit) => {
                                    let sub_idx = self.make_two_slot_node(
                                        existing_pt,
                                        Slot::Leaf(existing_pt, existing_val),
                                        pt,
                                        Slot::Leaf(pt, val),
                                        diff_bit,
                                    );
                                    self.nodes[cur_idx].children[slot_idx] = Slot::Sub(sub_idx);
                                    return (slot, None);
                                }
                            }
                        }
                        Slot::Sub(child_idx) => {
                            parent = ParentLink::Child(cur_idx, slot_idx);
                            cur_idx = child_idx;
                        }
                    }
                }
            }
        }
    }

    pub fn get(&self, pt: Point) -> Option<u64> {
        let mut cur = self.root?;
        loop {
            match cur {
                Slot::Leaf(p, val) => {
                    return if p == pt { Some(val) } else { None };
                }
                Slot::Sub(idx) => {
                    let node = &self.nodes[idx];
                    if !prefix_matches_simd(pt, node.infix, node.bit_pos) {
                        return None;
                    }
                    let hc = hc_pos(pt, node.bit_pos);
                    let bit_mask = 1u16 << hc;
                    if (node.occ_mask & bit_mask) == 0 {
                        return None;
                    }
                    let slot_idx = (node.occ_mask & (bit_mask - 1)).count_ones() as usize;
                    cur = node.children[slot_idx];
                }
            }
        }
    }

    pub fn remove(&mut self, pt: Point) -> Option<u64> {
        let root_slot = self.root?;
        let (new_root, removed) = self.remove_from_slot(root_slot, pt);
        self.root = new_root;
        if removed.is_some() {
            self.len -= 1;
        }
        removed
    }

    fn remove_from_slot(&mut self, slot: Slot, pt: Point) -> (Option<Slot>, Option<u64>) {
        match slot {
            Slot::Leaf(p, val) => {
                if p == pt {
                    (None, Some(val))
                } else {
                    (Some(slot), None)
                }
            }
            Slot::Sub(idx) => {
                let bit_pos = self.nodes[idx].bit_pos;
                let infix = self.nodes[idx].infix;
                if !prefix_matches_simd(pt, infix, bit_pos) {
                    return (Some(slot), None);
                }
                let hc = hc_pos(pt, bit_pos);
                let bit_mask = 1u16 << hc;
                let occ = self.nodes[idx].occ_mask;
                if (occ & bit_mask) == 0 {
                    return (Some(slot), None);
                }
                let slot_idx = (occ & (bit_mask - 1)).count_ones() as usize;
                let child = self.nodes[idx].children[slot_idx];
                let (new_child, removed) = self.remove_from_slot(child, pt);
                if removed.is_none() {
                    return (Some(slot), None);
                }

                match new_child {
                    Some(c) => {
                        self.nodes[idx].children[slot_idx] = c;
                        (Some(slot), removed)
                    }
                    None => {
                        self.nodes[idx].children.remove(slot_idx);
                        self.nodes[idx].occ_mask = occ & !bit_mask;
                        if self.nodes[idx].children.len() == 1 {
                            let survivor = self.nodes[idx].children[0];
                            self.free_node(idx);
                            (Some(survivor), removed)
                        } else {
                            (Some(slot), removed)
                        }
                    }
                }
            }
        }
    }

    pub fn range_query(&self, q_min: Point, q_max: Point, out: &mut Vec<(Point, u64)>) {
        out.clear();
        let Some(root_slot) = self.root else {
            return;
        };
        let mut stack: SmallVec<[Slot; 32]> = SmallVec::new();
        stack.push(root_slot);

        while let Some(slot) = stack.pop() {
            match slot {
                Slot::Leaf(pt, val) => {
                    if simd_point_in_box(pt, q_min, q_max) {
                        out.push((pt, val));
                    }
                }
                Slot::Sub(idx) => {
                    let node = &self.nodes[idx];
                    let (n_lo, n_hi) = node_bounds(node.infix, node.bit_pos);
                    if !simd_box_overlaps(n_lo, n_hi, q_min, q_max) {
                        continue;
                    }
                    let mut occ = node.occ_mask;
                    let mut child_i = 0usize;
                    while occ != 0 {
                        let hc = occ.trailing_zeros() as u8;
                        occ &= occ - 1;
                        let child = node.children[child_i];
                        child_i += 1;
                        match child {
                            Slot::Leaf(pt, val) => {
                                if simd_point_in_box(pt, q_min, q_max) {
                                    out.push((pt, val));
                                }
                            }
                            Slot::Sub(_) => {
                                let (c_lo, c_hi) = child_bounds(node.infix, node.bit_pos, hc);
                                if simd_box_overlaps(c_lo, c_hi, q_min, q_max) {
                                    stack.push(child);
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    pub fn knn_query(&self, center: Point, k: usize) -> Vec<(u128, Point, u64)> {
        let mut res = Vec::with_capacity(k);
        if k == 0 {
            return res;
        }
        let Some(root_slot) = self.root else {
            return res;
        };

        #[derive(Eq, PartialEq)]
        struct QueueItem {
            dist: u128,
            tie: u64,
            kind: u8, // 0 = leaf, 1 = node
            idx: usize,
            pt: Point,
            val: u64,
        }
        impl Ord for QueueItem {
            fn cmp(&self, other: &Self) -> core::cmp::Ordering {
                self.dist
                    .cmp(&other.dist)
                    .then_with(|| self.kind.cmp(&other.kind))
                    .then_with(|| self.tie.cmp(&other.tie))
            }
        }
        impl PartialOrd for QueueItem {
            fn partial_cmp(&self, other: &Self) -> Option<core::cmp::Ordering> {
                Some(self.cmp(other))
            }
        }

        let mut heap: BinaryHeap<Reverse<QueueItem>> = BinaryHeap::new();
        match root_slot {
            Slot::Leaf(pt, val) => {
                heap.push(Reverse(QueueItem {
                    dist: dist_sq_point(center, pt),
                    tie: val,
                    kind: 0,
                    idx: 0,
                    pt,
                    val,
                }));
            }
            Slot::Sub(idx) => {
                let node = &self.nodes[idx];
                let (lo, hi) = node_bounds(node.infix, node.bit_pos);
                heap.push(Reverse(QueueItem {
                    dist: dist_sq_box(center, lo, hi),
                    tie: idx as u64,
                    kind: 1,
                    idx,
                    pt: [0; 4],
                    val: 0,
                }));
            }
        }

        while let Some(Reverse(item)) = heap.pop() {
            if item.kind == 0 {
                res.push((item.dist, item.pt, item.val));
                if res.len() == k {
                    break;
                }
            } else {
                let node = &self.nodes[item.idx];
                let mut occ = node.occ_mask;
                let mut child_i = 0usize;
                while occ != 0 {
                    let hc = occ.trailing_zeros() as u8;
                    occ &= occ - 1;
                    let child = node.children[child_i];
                    child_i += 1;
                    match child {
                        Slot::Leaf(pt, val) => {
                            heap.push(Reverse(QueueItem {
                                dist: dist_sq_point(center, pt),
                                tie: val,
                                kind: 0,
                                idx: 0,
                                pt,
                                val,
                            }));
                        }
                        Slot::Sub(c_idx) => {
                            let (c_lo, c_hi) = child_bounds(node.infix, node.bit_pos, hc);
                            heap.push(Reverse(QueueItem {
                                dist: dist_sq_box(center, c_lo, c_hi),
                                tie: c_idx as u64,
                                kind: 1,
                                idx: c_idx,
                                pt: [0; 4],
                                val: 0,
                            }));
                        }
                    }
                }
            }
        }

        res
    }
}
