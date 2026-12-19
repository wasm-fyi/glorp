use crate::node::{
    extract_ikey, keylenx_from_slice, simd_bytes_eq, InteriorNode, LeafEntry, LeafNode,
    LeafSlotVal, Node, NodeId, KSUF_TAG, LAYER_TAG, WIDTH,
};
use core::cmp::Ordering;
use smallvec::SmallVec;

struct SplitResult {
    sep_ikey: u64,
    sep_long: bool,
    right_id: NodeId,
}

pub struct Masstree {
    pub nodes: Vec<Node>,
    pub root: NodeId,
    pub len: usize,
    pub layers_created: usize,
    pub splits: usize,
}

impl Masstree {
    pub fn new() -> Self {
        let nodes = vec![Node::Leaf(LeafNode::new())];
        Self {
            nodes,
            root: 0,
            len: 0,
            layers_created: 1,
            splits: 0,
        }
    }

    fn alloc_leaf(&mut self, leaf: LeafNode) -> NodeId {
        let id = self.nodes.len();
        self.nodes.push(Node::Leaf(leaf));
        id
    }

    fn alloc_interior(&mut self, intr: InteriorNode) -> NodeId {
        let id = self.nodes.len();
        self.nodes.push(Node::Interior(intr));
        id
    }

    pub fn get(&self, key: &[u8]) -> Option<u64> {
        let mut layer_root = self.root;
        let mut offset = 0usize;

        loop {
            let slice = &key[offset..];
            let ikey = extract_ikey(slice);
            let is_long = slice.len() > 8;

            // Descend B+Tree in current layer
            let mut cur = layer_root;
            loop {
                match &self.nodes[cur] {
                    Node::Interior(intr) => {
                        let cidx = intr.find_child_idx(ikey, is_long);
                        cur = intr.children[cidx];
                    }
                    Node::Leaf(leaf) => {
                        let (pos, exact) = leaf.lower_bound(ikey, is_long);
                        if !exact {
                            return None;
                        }
                        let slot = leaf.perm.get(pos);
                        let e = &leaf.entries[slot];
                        if !is_long {
                            if e.keylenx as usize != slice.len() {
                                return None;
                            }
                            return match e.val {
                                LeafSlotVal::Value(v) => Some(v),
                                _ => None,
                            };
                        } else {
                            let rem = &slice[8..];
                            match e.val {
                                LeafSlotVal::Value(v) => {
                                    if e.keylenx == KSUF_TAG && simd_bytes_eq(&e.suffix, rem) {
                                        return Some(v);
                                    }
                                    return None;
                                }
                                LeafSlotVal::Layer(next_root) => {
                                    layer_root = next_root;
                                    offset += 8;
                                    break;
                                }
                                LeafSlotVal::Empty => return None,
                            }
                        }
                    }
                }
            }
        }
    }

    pub fn insert(&mut self, key: &[u8], value: u64) -> Option<u64> {
        let mut layer_root = self.root;
        let mut offset = 0usize;
        let mut path: SmallVec<[NodeId; 8]> = SmallVec::new();
        let mut is_top_layer = true;

        loop {
            path.clear();
            let slice = &key[offset..];
            let ikey = extract_ikey(slice);
            let is_long = slice.len() > 8;

            // Find leaf in current layer
            let mut cur = layer_root;
            loop {
                match &self.nodes[cur] {
                    Node::Interior(intr) => {
                        path.push(cur);
                        let cidx = intr.find_child_idx(ikey, is_long);
                        cur = intr.children[cidx];
                    }
                    Node::Leaf(_) => break,
                }
            }

            // Inspect leaf for exact slot or suffix conflict
            enum Action {
                InsertInline(usize),
                UpdateInline(usize, u64),
                UpdateKsuf(usize, u64),
                PromoteToLayer(usize),
                DescendLayer(NodeId),
                SplitAndInsert,
            }

            let action = match &self.nodes[cur] {
                Node::Leaf(leaf) => {
                    let (pos, exact) = leaf.lower_bound(ikey, is_long);
                    if exact {
                        let slot = leaf.perm.get(pos);
                        let e = &leaf.entries[slot];
                        if !is_long {
                            if e.keylenx as usize == slice.len() {
                                let old = match e.val {
                                    LeafSlotVal::Value(v) => v,
                                    _ => 0,
                                };
                                Action::UpdateInline(slot, old)
                            } else {
                                // Same 8-byte ikey (padded with 0s), different short lengths (e.g. "a" vs "a\0")
                                // In ASCII database keys trailing NUL isn't used, handle via ordered length check:
                                if leaf.perm.size() < WIDTH {
                                    Action::InsertInline(pos)
                                } else {
                                    Action::SplitAndInsert
                                }
                            }
                        } else {
                            let rem = &slice[8..];
                            match e.val {
                                LeafSlotVal::Value(old) => {
                                    if e.keylenx == KSUF_TAG && simd_bytes_eq(&e.suffix, rem) {
                                        Action::UpdateKsuf(slot, old)
                                    } else {
                                        Action::PromoteToLayer(slot)
                                    }
                                }
                                LeafSlotVal::Layer(next_root) => Action::DescendLayer(next_root),
                                LeafSlotVal::Empty => Action::InsertInline(pos),
                            }
                        }
                    } else if leaf.perm.size() < WIDTH {
                        Action::InsertInline(pos)
                    } else {
                        Action::SplitAndInsert
                    }
                }
                Node::Interior(_) => unreachable!(),
            };

            match action {
                Action::UpdateInline(slot, old) | Action::UpdateKsuf(slot, old) => {
                    if let Node::Leaf(ref mut leaf) = self.nodes[cur] {
                        leaf.entries[slot].val = LeafSlotVal::Value(value);
                    }
                    return Some(old);
                }
                Action::DescendLayer(next_root) => {
                    layer_root = next_root;
                    offset += 8;
                    is_top_layer = false;
                }
                Action::PromoteToLayer(slot) => {
                    // Extract existing (suffix, value), build deeper B+Tree layer
                    let (old_suf, old_val) = match &mut self.nodes[cur] {
                        Node::Leaf(leaf) => {
                            let old_val = match leaf.entries[slot].val {
                                LeafSlotVal::Value(v) => v,
                                _ => unreachable!(),
                            };
                            let old_suf = core::mem::take(&mut leaf.entries[slot].suffix);
                            (old_suf, old_val)
                        }
                        _ => unreachable!(),
                    };
                    let new_subroot = self.build_layer_for_pair(&old_suf, old_val, &slice[8..], value);
                    if let Node::Leaf(ref mut leaf) = self.nodes[cur] {
                        leaf.entries[slot].keylenx = LAYER_TAG;
                        leaf.entries[slot].val = LeafSlotVal::Layer(new_subroot);
                    }
                    self.len += 1;
                    return None;
                }
                Action::InsertInline(pos) => {
                    if let Node::Leaf(ref mut leaf) = self.nodes[cur] {
                        let slot = leaf.perm.insert_from_back(pos);
                        let e = &mut leaf.entries[slot];
                        e.ikey = ikey;
                        e.keylenx = keylenx_from_slice(slice);
                        e.val = LeafSlotVal::Value(value);
                        e.suffix.clear();
                        if is_long {
                            e.suffix.extend_from_slice(&slice[8..]);
                        }
                    }
                    self.len += 1;
                    return None;
                }
                Action::SplitAndInsert => {
                    let entry = LeafEntry {
                        ikey,
                        keylenx: keylenx_from_slice(slice),
                        val: LeafSlotVal::Value(value),
                        suffix: if is_long {
                            SmallVec::from_slice(&slice[8..])
                        } else {
                            SmallVec::new()
                        },
                    };
                    let new_root = self.split_leaf_and_propagate(layer_root, &path, cur, entry);
                    if new_root != layer_root {
                        if is_top_layer {
                            self.root = new_root;
                        } else {
                            // Update parent layer's Layer(layer_root) pointer? Actually if we store
                            // sub-layer roots directly in parent LeafSlotVal::Layer, we should pass
                            // parent info OR keep a tiny layer-indirection table!
                            // Wait: checking! Let's handle sub-layer root growth cleanly!
                            self.update_sublayer_root(layer_root, new_root);
                        }
                    }
                    self.len += 1;
                    return None;
                }
            }
        }
    }

    fn update_sublayer_root(&mut self, old_root: NodeId, new_root: NodeId) {
        // Scan parent leaf slots referencing `old_root` (rare sub-layer split)
        for node in &mut self.nodes {
            if let Node::Leaf(ref mut leaf) = node {
                let n = leaf.perm.size();
                for p in 0..n {
                    let slot = leaf.perm.get(p);
                    if let LeafSlotVal::Layer(rid) = leaf.entries[slot].val {
                        if rid == old_root {
                            leaf.entries[slot].val = LeafSlotVal::Layer(new_root);
                            return;
                        }
                    }
                }
            }
        }
    }

    fn build_layer_for_pair(
        &mut self,
        s1: &[u8],
        v1: u64,
        s2: &[u8],
        v2: u64,
    ) -> NodeId {
        self.layers_created += 1;
        let ik1 = extract_ikey(s1);
        let ik2 = extract_ikey(s2);
        let long1 = s1.len() > 8;
        let long2 = s2.len() > 8;

        let mut leaf = LeafNode::new();
        if ik1 == ik2 && long1 && long2 {
            // Recurse deeper if next 8 bytes also match
            let sub = self.build_layer_for_pair(&s1[8..], v1, &s2[8..], v2);
            let slot = leaf.perm.insert_from_back(0);
            leaf.entries[slot] = LeafEntry {
                ikey: ik1,
                keylenx: LAYER_TAG,
                val: LeafSlotVal::Layer(sub),
                suffix: SmallVec::new(),
            };
        } else {
            let ord = match ik1.cmp(&ik2) {
                Ordering::Equal => long1.cmp(&long2),
                o => o,
            };
            let (first, second) = if ord != Ordering::Greater {
                ((s1, v1, ik1, long1), (s2, v2, ik2, long2))
            } else {
                ((s2, v2, ik2, long2), (s1, v1, ik1, long1))
            };
            let sl0 = leaf.perm.insert_from_back(0);
            leaf.entries[sl0] = LeafEntry {
                ikey: first.2,
                keylenx: keylenx_from_slice(first.0),
                val: LeafSlotVal::Value(first.1),
                suffix: if first.3 {
                    SmallVec::from_slice(&first.0[8..])
                } else {
                    SmallVec::new()
                },
            };
            let sl1 = leaf.perm.insert_from_back(1);
            leaf.entries[sl1] = LeafEntry {
                ikey: second.2,
                keylenx: keylenx_from_slice(second.0),
                val: LeafSlotVal::Value(second.1),
                suffix: if second.3 {
                    SmallVec::from_slice(&second.0[8..])
                } else {
                    SmallVec::new()
                },
            };
        }
        self.alloc_leaf(leaf)
    }

    fn split_leaf_and_propagate(
        &mut self,
        layer_root: NodeId,
        path: &[NodeId],
        leaf_id: NodeId,
        new_entry: LeafEntry,
    ) -> NodeId {
        self.splits += 1;
        // Collect all 15 existing entries + new_entry in sorted order
        let mut all: SmallVec<[LeafEntry; WIDTH + 1]> = SmallVec::new();
        let old_next;
        {
            let leaf = match &self.nodes[leaf_id] {
                Node::Leaf(l) => l,
                _ => unreachable!(),
            };
            old_next = leaf.next;
            let n = leaf.perm.size();
            let mut inserted = false;
            let new_long = new_entry.keylenx > 8;
            for i in 0..n {
                let slot = leaf.perm.get(i);
                let cur = &leaf.entries[slot];
                if !inserted {
                    let cur_long = cur.keylenx > 8;
                    let cmp = match new_entry.ikey.cmp(&cur.ikey) {
                        Ordering::Equal => new_long.cmp(&cur_long),
                        o => o,
                    };
                    if cmp == Ordering::Less {
                        all.push(new_entry.clone());
                        inserted = true;
                    }
                }
                all.push(cur.clone());
            }
            if !inserted {
                all.push(new_entry);
            }
        }

        let mid = all.len() / 2; // 8 left, 8 right
        let sep_ikey = all[mid].ikey;
        let sep_long = all[mid].keylenx > 8;

        let mut right_leaf = LeafNode::new();
        for (i, item) in all[mid..].iter().enumerate() {
            let slot = right_leaf.perm.insert_from_back(i);
            right_leaf.entries[slot] = item.clone();
        }
        right_leaf.prev = Some(leaf_id);
        right_leaf.next = old_next;
        let right_id = self.alloc_leaf(right_leaf);

        if let Some(nxt_id) = old_next {
            if let Node::Leaf(ref mut nxt) = self.nodes[nxt_id] {
                nxt.prev = Some(right_id);
            }
        }

        let mut left_leaf = LeafNode::new();
        for (i, item) in all[..mid].iter().enumerate() {
            let slot = left_leaf.perm.insert_from_back(i);
            left_leaf.entries[slot] = item.clone();
        }
        left_leaf.prev = match &self.nodes[leaf_id] {
            Node::Leaf(l) => l.prev,
            _ => None,
        };
        left_leaf.next = Some(right_id);
        self.nodes[leaf_id] = Node::Leaf(left_leaf);

        let mut split = SplitResult {
            sep_ikey,
            sep_long,
            right_id,
        };

        // Propagate split up interior path
        for &parent_id in path.iter().rev() {
            let needs_split = match &self.nodes[parent_id] {
                Node::Interior(intr) => intr.nkeys >= WIDTH,
                _ => unreachable!(),
            };
            if !needs_split {
                if let Node::Interior(ref mut intr) = self.nodes[parent_id] {
                    let pos = intr.find_child_idx(split.sep_ikey, split.sep_long);
                    for i in (pos..intr.nkeys).rev() {
                        intr.ikeys[i + 1] = intr.ikeys[i];
                        intr.is_long[i + 1] = intr.is_long[i];
                        intr.children[i + 2] = intr.children[i + 1];
                    }
                    intr.ikeys[pos] = split.sep_ikey;
                    intr.is_long[pos] = split.sep_long;
                    intr.children[pos + 1] = split.right_id;
                    intr.nkeys += 1;
                }
                return layer_root;
            }

            // Split interior node
            self.splits += 1;
            let (mut tmp_ikeys, mut tmp_long, mut tmp_ch) = {
                let intr = match &self.nodes[parent_id] {
                    Node::Interior(i) => i,
                    _ => unreachable!(),
                };
                let pos = intr.find_child_idx(split.sep_ikey, split.sep_long);
                let mut ks = [0u64; WIDTH + 1];
                let mut ls = [false; WIDTH + 1];
                let mut cs = [0usize; WIDTH + 2];
                for i in 0..pos {
                    ks[i] = intr.ikeys[i];
                    ls[i] = intr.is_long[i];
                }
                ks[pos] = split.sep_ikey;
                ls[pos] = split.sep_long;
                for i in pos..WIDTH {
                    ks[i + 1] = intr.ikeys[i];
                    ls[i + 1] = intr.is_long[i];
                }
                for i in 0..=pos {
                    cs[i] = intr.children[i];
                }
                cs[pos + 1] = split.right_id;
                for i in (pos + 1)..=WIDTH {
                    cs[i + 1] = intr.children[i];
                }
                (ks, ls, cs)
            };
            let _ = (&mut tmp_ikeys, &mut tmp_long, &mut tmp_ch);

            let imid = (WIDTH + 1) / 2; // 8
            let up_ikey = tmp_ikeys[imid];
            let up_long = tmp_long[imid];

            let mut left_i = InteriorNode::new();
            left_i.nkeys = imid;
            for i in 0..imid {
                left_i.ikeys[i] = tmp_ikeys[i];
                left_i.is_long[i] = tmp_long[i];
                left_i.children[i] = tmp_ch[i];
            }
            left_i.children[imid] = tmp_ch[imid];

            let rkeys = WIDTH - imid;
            let mut right_i = InteriorNode::new();
            right_i.nkeys = rkeys;
            for i in 0..rkeys {
                right_i.ikeys[i] = tmp_ikeys[imid + 1 + i];
                right_i.is_long[i] = tmp_long[imid + 1 + i];
                right_i.children[i] = tmp_ch[imid + 1 + i];
            }
            right_i.children[rkeys] = tmp_ch[WIDTH + 1];

            self.nodes[parent_id] = Node::Interior(left_i);
            let new_right_id = self.alloc_interior(right_i);
            split = SplitResult {
                sep_ikey: up_ikey,
                sep_long: up_long,
                right_id: new_right_id,
            };
        }

        // Create new root for this layer
        let mut new_root = InteriorNode::new();
        new_root.nkeys = 1;
        new_root.ikeys[0] = split.sep_ikey;
        new_root.is_long[0] = split.sep_long;
        new_root.children[0] = layer_root;
        new_root.children[1] = split.right_id;
        self.alloc_interior(new_root)
    }

    pub fn remove(&mut self, key: &[u8]) -> Option<u64> {
        let mut layer_root = self.root;
        let mut offset = 0usize;

        loop {
            let slice = &key[offset..];
            let ikey = extract_ikey(slice);
            let is_long = slice.len() > 8;

            let mut cur = layer_root;
            loop {
                match &self.nodes[cur] {
                    Node::Interior(intr) => {
                        let cidx = intr.find_child_idx(ikey, is_long);
                        cur = intr.children[cidx];
                    }
                    Node::Leaf(_) => break,
                }
            }

            let next_layer = match &mut self.nodes[cur] {
                Node::Leaf(leaf) => {
                    let (pos, exact) = leaf.lower_bound(ikey, is_long);
                    if !exact {
                        return None;
                    }
                    let slot = leaf.perm.get(pos);
                    let e = &leaf.entries[slot];
                    if !is_long {
                        if e.keylenx as usize != slice.len() {
                            return None;
                        }
                        let old = match e.val {
                            LeafSlotVal::Value(v) => v,
                            _ => return None,
                        };
                        let freed = leaf.perm.remove_at(pos);
                        leaf.entries[freed] = LeafEntry::empty();
                        self.len -= 1;
                        return Some(old);
                    } else {
                        let rem = &slice[8..];
                        match e.val {
                            LeafSlotVal::Value(v) => {
                                if e.keylenx == KSUF_TAG && simd_bytes_eq(&e.suffix, rem) {
                                    let freed = leaf.perm.remove_at(pos);
                                    leaf.entries[freed] = LeafEntry::empty();
                                    self.len -= 1;
                                    return Some(v);
                                }
                                return None;
                            }
                            LeafSlotVal::Layer(nr) => nr,
                            LeafSlotVal::Empty => return None,
                        }
                    }
                }
                _ => unreachable!(),
            };
            layer_root = next_layer;
            offset += 8;
        }
    }

    pub fn scan_from(&self, start_key: &[u8], limit: usize, out: &mut Vec<(Vec<u8>, u64)>) {
        out.clear();
        let mut prefix: Vec<u8> = Vec::new();
        self.scan_layer(self.root, start_key, 0, true, limit, &mut prefix, out);
    }

    fn scan_layer(
        &self,
        layer_root: NodeId,
        start_key: &[u8],
        offset: usize,
        mut apply_lower_bound: bool,
        limit: usize,
        prefix: &mut Vec<u8>,
        out: &mut Vec<(Vec<u8>, u64)>,
    ) {
        if out.len() >= limit {
            return;
        }
        let mut cur = layer_root;
        if apply_lower_bound && offset <= start_key.len() {
            let slice = &start_key[offset..];
            let ikey = extract_ikey(slice);
            let is_long = slice.len() > 8;
            loop {
                match &self.nodes[cur] {
                    Node::Interior(intr) => {
                        let cidx = intr.find_child_idx(ikey, is_long);
                        cur = intr.children[cidx];
                    }
                    Node::Leaf(_) => break,
                }
            }
        } else {
            // Leftmost leaf of sub-layer
            loop {
                match &self.nodes[cur] {
                    Node::Interior(intr) => cur = intr.children[0],
                    Node::Leaf(_) => break,
                }
            }
        }

        let start_slice = if apply_lower_bound && offset <= start_key.len() {
            &start_key[offset..]
        } else {
            &[]
        };
        let start_ikey = extract_ikey(start_slice);
        let start_long = start_slice.len() > 8;

        while let Some(leaf_id) = Some(cur) {
            let leaf = match &self.nodes[leaf_id] {
                Node::Leaf(l) => l,
                _ => unreachable!(),
            };
            let n = leaf.perm.size();
            let start_pos = if apply_lower_bound {
                let (p, _) = leaf.lower_bound(start_ikey, start_long);
                p
            } else {
                0
            };

            for pos in start_pos..n {
                if out.len() >= limit {
                    return;
                }
                let slot = leaf.perm.get(pos);
                let e = &leaf.entries[slot];
                let bytes8 = e.ikey.to_be_bytes();
                match e.val {
                    LeafSlotVal::Value(v) => {
                        let mut full = prefix.clone();
                        if e.keylenx <= 8 {
                            full.extend_from_slice(&bytes8[..(e.keylenx as usize)]);
                        } else {
                            full.extend_from_slice(&bytes8);
                            full.extend_from_slice(&e.suffix);
                        }
                        if !apply_lower_bound || full.as_slice() >= start_key {
                            out.push((full, v));
                        }
                    }
                    LeafSlotVal::Layer(sub_root) => {
                        let prev_len = prefix.len();
                        prefix.extend_from_slice(&bytes8);
                        let sub_bound = apply_lower_bound && start_slice.len() >= 8 && extract_ikey(start_slice) == e.ikey;
                        self.scan_layer(
                            sub_root,
                            start_key,
                            offset + 8,
                            sub_bound,
                            limit,
                            prefix,
                            out,
                        );
                        prefix.truncate(prev_len);
                    }
                    LeafSlotVal::Empty => {}
                }
            }
            apply_lower_bound = false;
            match leaf.next {
                Some(nxt) => cur = nxt,
                None => break,
            }
        }
    }
}
