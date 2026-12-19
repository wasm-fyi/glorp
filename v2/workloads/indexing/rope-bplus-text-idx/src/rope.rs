#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;
use smallvec::SmallVec;

pub const ORDER: usize = 16;
pub const MIN_CHILDREN: usize = ORDER / 2; // 8
pub const LEAF_MAX_BYTES: usize = 256;
pub const LEAF_TARGET_BYTES: usize = 128;

#[derive(Clone, Copy, Default, PartialEq, Eq, Debug)]
pub struct TextSummary {
    pub bytes: u32,
    pub chars: u32,
    pub lines: u32,
}

impl TextSummary {
    #[inline]
    pub fn add(self, other: Self) -> Self {
        Self {
            bytes: self.bytes + other.bytes,
            chars: self.chars + other.chars,
            lines: self.lines + other.lines,
        }
    }
}

/// SIMD128 calculation of byte length, UTF-8 codepoint count, and '\n' count.
pub fn summarize_utf8(bytes: &[u8]) -> TextSummary {
    let mut chars = 0u32;
    let mut lines = 0u32;
    let mut i = 0usize;

    #[cfg(target_arch = "wasm32")]
    unsafe {
        let v_nl = i8x16_splat(b'\n' as i8);
        let v_cont_thresh = i8x16_splat(-65i8);
        while i + 16 <= bytes.len() {
            let chunk = v128_load(bytes.as_ptr().add(i) as *const v128);
            let nl_mask = i8x16_bitmask(i8x16_eq(chunk, v_nl)) as u32;
            lines += nl_mask.count_ones();
            // UTF-8 leading/ASCII bytes have signed i8 >= -64 (i.e. > -65).
            let lead_mask = i8x16_bitmask(i8x16_gt(chunk, v_cont_thresh)) as u32;
            chars += lead_mask.count_ones();
            i += 16;
        }
    }

    while i < bytes.len() {
        let b = bytes[i];
        if b == b'\n' {
            lines += 1;
        }
        if (b & 0xC0) != 0x80 {
            chars += 1;
        }
        i += 1;
    }

    TextSummary {
        bytes: bytes.len() as u32,
        chars,
        lines,
    }
}

#[inline]
fn floor_char_boundary(s: &[u8], mut idx: usize) -> usize {
    if idx >= s.len() {
        return s.len();
    }
    while idx > 0 && (s[idx] & 0xC0) == 0x80 {
        idx -= 1;
    }
    idx
}

#[inline]
fn ceil_char_boundary(s: &[u8], mut idx: usize) -> usize {
    if idx >= s.len() {
        return s.len();
    }
    while idx < s.len() && (s[idx] & 0xC0) == 0x80 {
        idx += 1;
    }
    idx
}

#[derive(Clone)]
pub struct LeafNode {
    pub text: Vec<u8>,
    pub summary: TextSummary,
}

impl LeafNode {
    pub fn new(slice: &[u8]) -> Self {
        let text = slice.to_vec();
        let summary = summarize_utf8(&text);
        Self { text, summary }
    }

    pub fn recompute(&mut self) {
        self.summary = summarize_utf8(&self.text);
    }
}

#[derive(Clone)]
pub struct InternalNode {
    pub summaries: SmallVec<[TextSummary; ORDER]>,
    pub children: SmallVec<[Box<Node>; ORDER]>,
    pub total: TextSummary,
}

impl InternalNode {
    pub fn new() -> Self {
        Self {
            summaries: SmallVec::new(),
            children: SmallVec::new(),
            total: TextSummary::default(),
        }
    }

    pub fn recompute(&mut self) {
        let mut tot = TextSummary::default();
        for (i, ch) in self.children.iter().enumerate() {
            let s = ch.summary();
            self.summaries[i] = s;
            tot = tot.add(s);
        }
        self.total = tot;
    }
}

#[derive(Clone)]
pub enum Node {
    Leaf(LeafNode),
    Internal(InternalNode),
}

impl Node {
    #[inline]
    pub fn summary(&self) -> TextSummary {
        match self {
            Node::Leaf(l) => l.summary,
            Node::Internal(n) => n.total,
        }
    }

    #[inline]
    pub fn len_children(&self) -> usize {
        match self {
            Node::Leaf(l) => l.text.len(),
            Node::Internal(n) => n.children.len(),
        }
    }

    #[inline]
    pub fn is_leaf(&self) -> bool {
        matches!(self, Node::Leaf(_))
    }
}

pub struct BPlusRope {
    pub root: Box<Node>,
}

impl BPlusRope {
    pub fn from_str(s: &str) -> Self {
        let bytes = s.as_bytes();
        if bytes.len() <= LEAF_MAX_BYTES {
            return Self {
                root: Box::new(Node::Leaf(LeafNode::new(bytes))),
            };
        }

        // Chunk input into balanced leaf nodes on UTF-8 boundaries.
        let mut level: Vec<Box<Node>> = Vec::new();
        let mut pos = 0usize;
        while pos < bytes.len() {
            let mut end = (pos + LEAF_TARGET_BYTES).min(bytes.len());
            if end < bytes.len() {
                end = floor_char_boundary(bytes, end);
                if end == pos {
                    end = ceil_char_boundary(bytes, pos + 1);
                }
            }
            level.push(Box::new(Node::Leaf(LeafNode::new(&bytes[pos..end]))));
            pos = end;
        }

        // Bottom-up Order-16 B+Tree construction ensuring every node has >= MIN_CHILDREN.
        while level.len() > 1 {
            let mut next_level: Vec<Box<Node>> = Vec::new();
            let mut idx = 0usize;
            while idx < level.len() {
                let rem = level.len() - idx;
                let take = if rem <= ORDER {
                    rem
                } else if rem < ORDER + MIN_CHILDREN {
                    rem / 2
                } else {
                    ORDER
                };
                let mut internal = InternalNode::new();
                for _ in 0..take {
                    let child = level[idx].clone();
                    internal.summaries.push(child.summary());
                    internal.children.push(child);
                    idx += 1;
                }
                internal.recompute();
                next_level.push(Box::new(Node::Internal(internal)));
            }
            level = next_level;
        }

        Self {
            root: level.pop().unwrap(),
        }
    }

    #[inline]
    pub fn summary(&self) -> TextSummary {
        self.root.summary()
    }

    #[inline]
    pub fn byte_len(&self) -> usize {
        self.root.summary().bytes as usize
    }

    #[inline]
    pub fn char_len(&self) -> usize {
        self.root.summary().chars as usize
    }

    #[inline]
    pub fn line_count(&self) -> usize {
        self.root.summary().lines as usize + 1
    }

    pub fn insert_str(&mut self, byte_off: usize, text: &str) {
        if text.is_empty() {
            return;
        }
        let byte_off = byte_off.min(self.byte_len());
        let data = text.as_bytes();
        // Insert in chunks <= LEAF_MAX_BYTES so single insert splits cleanly.
        let mut off = byte_off;
        let mut pos = 0usize;
        while pos < data.len() {
            let mut end = (pos + LEAF_TARGET_BYTES).min(data.len());
            if end < data.len() {
                end = floor_char_boundary(data, end);
                if end == pos {
                    end = ceil_char_boundary(data, pos + 1);
                }
            }
            let chunk = &data[pos..end];
            if let Some(split_node) = Self::insert_chunk(&mut self.root, off, chunk) {
                let mut new_root = InternalNode::new();
                let old_root = core::mem::replace(&mut self.root, Box::new(Node::Leaf(LeafNode::new(&[]))));
                new_root.summaries.push(old_root.summary());
                new_root.children.push(old_root);
                new_root.summaries.push(split_node.summary());
                new_root.children.push(split_node);
                new_root.recompute();
                self.root = Box::new(Node::Internal(new_root));
            }
            off += chunk.len();
            pos = end;
        }
    }

    fn insert_chunk(node: &mut Box<Node>, byte_off: usize, chunk: &[u8]) -> Option<Box<Node>> {
        match node.as_mut() {
            Node::Leaf(leaf) => {
                let off = floor_char_boundary(&leaf.text, byte_off.min(leaf.text.len()));
                leaf.text.splice(off..off, chunk.iter().copied());
                if leaf.text.len() <= LEAF_MAX_BYTES {
                    leaf.recompute();
                    None
                } else {
                    let mut mid = leaf.text.len() / 2;
                    mid = floor_char_boundary(&leaf.text, mid);
                    if mid == 0 {
                        mid = ceil_char_boundary(&leaf.text, 1);
                    }
                    let right_bytes = leaf.text.split_off(mid);
                    leaf.recompute();
                    Some(Box::new(Node::Leaf(LeafNode::new(&right_bytes))))
                }
            }
            Node::Internal(internal) => {
                let mut acc = 0usize;
                let mut child_idx = internal.children.len() - 1;
                for (i, s) in internal.summaries.iter().enumerate() {
                    let end = acc + s.bytes as usize;
                    if byte_off <= end {
                        child_idx = i;
                        break;
                    }
                    acc = end;
                }
                let local_off = byte_off.saturating_sub(acc);
                let extra = Self::insert_chunk(&mut internal.children[child_idx], local_off, chunk);
                internal.summaries[child_idx] = internal.children[child_idx].summary();
                if let Some(new_child) = extra {
                    internal.summaries.insert(child_idx + 1, new_child.summary());
                    internal.children.insert(child_idx + 1, new_child);
                    if internal.children.len() > ORDER {
                        let split_at = internal.children.len() / 2;
                        let mut right = InternalNode::new();
                        for ch in internal.children.drain(split_at..) {
                            right.summaries.push(ch.summary());
                            right.children.push(ch);
                        }
                        internal.summaries.truncate(split_at);
                        internal.recompute();
                        right.recompute();
                        return Some(Box::new(Node::Internal(right)));
                    }
                }
                internal.recompute();
                None
            }
        }
    }

    pub fn delete_range(&mut self, start_byte: usize, end_byte: usize) {
        let total = self.byte_len();
        let start = start_byte.min(total);
        let end = end_byte.min(total);
        if start >= end {
            return;
        }
        Self::delete_rec(&mut self.root, start, end);
        // Collapse single-child internal root if needed.
        loop {
            let collapse = match self.root.as_ref() {
                Node::Internal(n) if n.children.len() == 1 => true,
                _ => false,
            };
            if !collapse {
                break;
            }
            if let Node::Internal(mut n) = core::mem::replace(
                self.root.as_mut(),
                Node::Leaf(LeafNode::new(&[])),
            ) {
                self.root = n.children.pop().unwrap();
            }
        }
    }

    fn delete_rec(node: &mut Box<Node>, start: usize, end: usize) {
        match node.as_mut() {
            Node::Leaf(leaf) => {
                let s = floor_char_boundary(&leaf.text, start.min(leaf.text.len()));
                let e = ceil_char_boundary(&leaf.text, end.min(leaf.text.len()));
                if s < e {
                    leaf.text.drain(s..e);
                    leaf.recompute();
                }
            }
            Node::Internal(internal) => {
                let mut acc = 0usize;
                let mut i = 0usize;
                while i < internal.children.len() {
                    let clen = internal.summaries[i].bytes as usize;
                    let cstart = acc;
                    let cend = acc + clen;
                    acc = cend;
                    if end <= cstart || start >= cend {
                        i += 1;
                        continue;
                    }
                    let ls = start.saturating_sub(cstart);
                    let le = (end - cstart).min(clen);
                    if ls == 0 && le == clen && internal.children.len() > 1 {
                        internal.children.remove(i);
                        internal.summaries.remove(i);
                        continue;
                    }
                    Self::delete_rec(&mut internal.children[i], ls, le);
                    if internal.children[i].summary().bytes == 0 && internal.children.len() > 1 {
                        internal.children.remove(i);
                        internal.summaries.remove(i);
                        continue;
                    }
                    internal.summaries[i] = internal.children[i].summary();
                    i += 1;
                }

                // Rebalance any underflowing child nodes.
                Self::rebalance_children(internal);
                internal.recompute();
            }
        }
    }

    fn rebalance_children(internal: &mut InternalNode) {
        let mut i = 0usize;
        while i < internal.children.len() && internal.children.len() > 1 {
            let underflow = match internal.children[i].as_ref() {
                Node::Leaf(l) => l.text.len() < LEAF_TARGET_BYTES / 3,
                Node::Internal(n) => n.children.len() < MIN_CHILDREN,
            };
            if !underflow {
                i += 1;
                continue;
            }
            if i + 1 < internal.children.len() {
                if Self::try_merge_or_borrow(internal, i, i + 1) {
                    continue;
                }
            }
            if i > 0 {
                if Self::try_merge_or_borrow(internal, i - 1, i) {
                    i -= 1;
                    continue;
                }
            }
            i += 1;
        }
    }

    fn try_merge_or_borrow(parent: &mut InternalNode, left_idx: usize, right_idx: usize) -> bool {
        let is_leaf = parent.children[left_idx].is_leaf();
        if is_leaf {
            let llen = parent.children[left_idx].len_children();
            let rlen = parent.children[right_idx].len_children();
            if llen + rlen <= LEAF_MAX_BYTES {
                let right_node = parent.children.remove(right_idx);
                parent.summaries.remove(right_idx);
                if let (Node::Leaf(l), Node::Leaf(r)) = (parent.children[left_idx].as_mut(), *right_node) {
                    l.text.extend_from_slice(&r.text);
                    l.recompute();
                }
                parent.summaries[left_idx] = parent.children[left_idx].summary();
                return true;
            }
            return false;
        }

        // Internal nodes: merge if combined <= ORDER, else borrow to balance >= MIN_CHILDREN.
        let lcnt = parent.children[left_idx].len_children();
        let rcnt = parent.children[right_idx].len_children();
        if lcnt + rcnt <= ORDER {
            let right_node = parent.children.remove(right_idx);
            parent.summaries.remove(right_idx);
            if let (Node::Internal(l), Node::Internal(r)) = (parent.children[left_idx].as_mut(), *right_node) {
                for ch in r.children {
                    l.summaries.push(ch.summary());
                    l.children.push(ch);
                }
                l.recompute();
            }
            parent.summaries[left_idx] = parent.children[left_idx].summary();
            return true;
        }

        // Borrow from richer sibling until both have >= MIN_CHILDREN.
        let mut changed = false;
        let (left_slice, right_slice) = parent.children.split_at_mut(right_idx);
        if let (Node::Internal(l), Node::Internal(r)) = (left_slice[left_idx].as_mut(), right_slice[0].as_mut()) {
            while l.children.len() < MIN_CHILDREN && r.children.len() > MIN_CHILDREN {
                let ch = r.children.remove(0);
                r.summaries.remove(0);
                l.summaries.push(ch.summary());
                l.children.push(ch);
                changed = true;
            }
            while r.children.len() < MIN_CHILDREN && l.children.len() > MIN_CHILDREN {
                let ch = l.children.pop().unwrap();
                l.summaries.pop();
                r.summaries.insert(0, ch.summary());
                r.children.insert(0, ch);
                changed = true;
            }
            if changed {
                l.recompute();
                r.recompute();
            }
        }
        parent.summaries[left_idx] = parent.children[left_idx].summary();
        parent.summaries[right_idx] = parent.children[right_idx].summary();
        changed
    }

    pub fn byte_to_char(&self, byte_off: usize) -> usize {
        Self::byte_to_char_rec(&self.root, byte_off.min(self.byte_len()))
    }

    fn byte_to_char_rec(node: &Node, byte_off: usize) -> usize {
        match node {
            Node::Leaf(l) => {
                let off = floor_char_boundary(&l.text, byte_off.min(l.text.len()));
                summarize_utf8(&l.text[..off]).chars as usize
            }
            Node::Internal(n) => {
                let mut acc_b = 0usize;
                let mut acc_c = 0usize;
                for (i, s) in n.summaries.iter().enumerate() {
                    let b = s.bytes as usize;
                    if byte_off < acc_b + b || i + 1 == n.children.len() {
                        return acc_c + Self::byte_to_char_rec(&n.children[i], byte_off.saturating_sub(acc_b));
                    }
                    acc_b += b;
                    acc_c += s.chars as usize;
                }
                acc_c
            }
        }
    }

    pub fn char_to_byte(&self, char_off: usize) -> usize {
        Self::char_to_byte_rec(&self.root, char_off.min(self.char_len()))
    }

    fn char_to_byte_rec(node: &Node, mut char_off: usize) -> usize {
        match node {
            Node::Leaf(l) => {
                if char_off == 0 {
                    return 0;
                }
                let mut seen = 0usize;
                for (idx, &b) in l.text.iter().enumerate() {
                    if (b & 0xC0) != 0x80 {
                        if seen == char_off {
                            return idx;
                        }
                        seen += 1;
                    }
                }
                l.text.len()
            }
            Node::Internal(n) => {
                let mut acc_b = 0usize;
                for (i, s) in n.summaries.iter().enumerate() {
                    let c = s.chars as usize;
                    if char_off < c || i + 1 == n.children.len() {
                        return acc_b + Self::char_to_byte_rec(&n.children[i], char_off);
                    }
                    char_off -= c;
                    acc_b += s.bytes as usize;
                }
                acc_b
            }
        }
    }

    pub fn line_to_byte(&self, line_idx: usize) -> usize {
        if line_idx == 0 {
            return 0;
        }
        let max_line = self.summary().lines as usize;
        if line_idx > max_line {
            return self.byte_len();
        }
        Self::nth_newline_end(&self.root, line_idx)
    }

    fn nth_newline_end(node: &Node, mut n_lf: usize) -> usize {
        match node {
            Node::Leaf(l) => {
                let mut seen = 0usize;
                for (idx, &b) in l.text.iter().enumerate() {
                    if b == b'\n' {
                        seen += 1;
                        if seen == n_lf {
                            return idx + 1;
                        }
                    }
                }
                l.text.len()
            }
            Node::Internal(n) => {
                let mut acc_b = 0usize;
                for (i, s) in n.summaries.iter().enumerate() {
                    let lf = s.lines as usize;
                    if n_lf <= lf {
                        return acc_b + Self::nth_newline_end(&n.children[i], n_lf);
                    }
                    n_lf -= lf;
                    acc_b += s.bytes as usize;
                }
                acc_b
            }
        }
    }

    pub fn byte_to_line_char_col(&self, byte_off: usize) -> (usize, usize) {
        let off = byte_off.min(self.byte_len());
        let line = Self::count_lines_before(&self.root, off);
        let line_start = self.line_to_byte(line);
        let c_start = self.byte_to_char(line_start);
        let c_off = self.byte_to_char(off);
        (line, c_off - c_start)
    }

    fn count_lines_before(node: &Node, byte_off: usize) -> usize {
        match node {
            Node::Leaf(l) => {
                let off = byte_off.min(l.text.len());
                summarize_utf8(&l.text[..off]).lines as usize
            }
            Node::Internal(n) => {
                let mut acc_b = 0usize;
                let mut acc_l = 0usize;
                for (i, s) in n.summaries.iter().enumerate() {
                    let b = s.bytes as usize;
                    if byte_off < acc_b + b || i + 1 == n.children.len() {
                        return acc_l + Self::count_lines_before(&n.children[i], byte_off.saturating_sub(acc_b));
                    }
                    acc_b += b;
                    acc_l += s.lines as usize;
                }
                acc_l
            }
        }
    }

    pub fn read_byte_slice(&self, start: usize, end: usize, out: &mut Vec<u8>) {
        out.clear();
        let total = self.byte_len();
        let s = start.min(total);
        let e = end.min(total);
        if s >= e {
            return;
        }
        Self::collect_slice(&self.root, s, e, out);
    }

    fn collect_slice(node: &Node, start: usize, end: usize, out: &mut Vec<u8>) {
        match node {
            Node::Leaf(l) => {
                let s = start.min(l.text.len());
                let e = end.min(l.text.len());
                if s < e {
                    out.extend_from_slice(&l.text[s..e]);
                }
            }
            Node::Internal(n) => {
                let mut acc = 0usize;
                for (i, sum) in n.summaries.iter().enumerate() {
                    let clen = sum.bytes as usize;
                    let cs = acc;
                    let ce = acc + clen;
                    acc = ce;
                    if end <= cs {
                        break;
                    }
                    if start < ce {
                        Self::collect_slice(
                            &n.children[i],
                            start.saturating_sub(cs),
                            (end - cs).min(clen),
                            out,
                        );
                    }
                }
            }
        }
    }

    pub fn verify_invariants(&self) -> Result<u32, u32> {
        let mut leaf_depth: Option<u32> = None;
        let mut node_count = 0u32;
        Self::verify_rec(&self.root, 0, true, &mut leaf_depth, &mut node_count)?;
        Ok(node_count)
    }

    fn verify_rec(
        node: &Node,
        depth: u32,
        is_root: bool,
        leaf_depth: &mut Option<u32>,
        node_count: &mut u32,
    ) -> Result<TextSummary, u32> {
        *node_count += 1;
        match node {
            Node::Leaf(l) => {
                match *leaf_depth {
                    None => *leaf_depth = Some(depth),
                    Some(d) if d != depth => return Err(1),
                    _ => {}
                }
                if core::str::from_utf8(&l.text).is_err() {
                    return Err(2);
                }
                let expected = summarize_utf8(&l.text);
                if expected != l.summary {
                    return Err(3);
                }
                if !is_root && l.text.is_empty() {
                    return Err(4);
                }
                Ok(l.summary)
            }
            Node::Internal(n) => {
                if n.children.len() != n.summaries.len() || n.children.len() > ORDER {
                    return Err(5);
                }
                if is_root && n.children.len() < 2 {
                    return Err(6);
                }
                if !is_root && n.children.len() < MIN_CHILDREN {
                    return Err(7);
                }
                let mut tot = TextSummary::default();
                for (i, ch) in n.children.iter().enumerate() {
                    let s = Self::verify_rec(ch, depth + 1, false, leaf_depth, node_count)?;
                    if s != n.summaries[i] {
                        return Err(8);
                    }
                    tot = tot.add(s);
                }
                if tot != n.total {
                    return Err(9);
                }
                Ok(tot)
            }
        }
    }
}
