use alloc::vec::Vec;

const NONE: u32 = 0;

#[derive(Clone, Copy)]
struct Node {
    key: u32,
    val: u64,
    left: u32,
    right: u32,
    height: u8,
    size: u32,
}

pub struct AvlTree {
    nodes: Vec<Node>,
    root: u32,
    free_head: u32,
}

impl AvlTree {
    pub fn with_capacity(cap: usize) -> Self {
        let mut nodes = Vec::with_capacity(cap + 1);
        // Sentinel slot 0 represents null
        nodes.push(Node {
            key: 0,
            val: 0,
            left: NONE,
            right: NONE,
            height: 0,
            size: 0,
        });
        Self {
            nodes,
            root: NONE,
            free_head: NONE,
        }
    }

    pub fn len(&self) -> u32 {
        self.nodes[self.root as usize].size
    }

    pub fn height(&self) -> u8 {
        self.nodes[self.root as usize].height
    }

    fn alloc_node(&mut self, key: u32, val: u64) -> u32 {
        if self.free_head != NONE {
            let idx = self.free_head;
            self.free_head = self.nodes[idx as usize].right;
            self.nodes[idx as usize] = Node {
                key,
                val,
                left: NONE,
                right: NONE,
                height: 1,
                size: 1,
            };
            return idx;
        }
        let idx = self.nodes.len() as u32;
        self.nodes.push(Node {
            key,
            val,
            left: NONE,
            right: NONE,
            height: 1,
            size: 1,
        });
        idx
    }

    fn free_node(&mut self, idx: u32) {
        if idx == NONE {
            return;
        }
        self.nodes[idx as usize].left = NONE;
        self.nodes[idx as usize].right = self.free_head;
        self.nodes[idx as usize].height = 0;
        self.nodes[idx as usize].size = 0;
        self.free_head = idx;
    }

    #[inline]
    fn update_meta(&mut self, idx: u32) {
        if idx == NONE {
            return;
        }
        let l = self.nodes[idx as usize].left as usize;
        let r = self.nodes[idx as usize].right as usize;
        let lh = self.nodes[l].height;
        let rh = self.nodes[r].height;
        self.nodes[idx as usize].height = 1 + if lh > rh { lh } else { rh };
        self.nodes[idx as usize].size = 1 + self.nodes[l].size + self.nodes[r].size;
    }

    #[inline]
    fn balance_factor(&self, idx: u32) -> i32 {
        if idx == NONE {
            return 0;
        }
        let l = self.nodes[idx as usize].left as usize;
        let r = self.nodes[idx as usize].right as usize;
        (self.nodes[l].height as i32) - (self.nodes[r].height as i32)
    }

    /// LL rotation (right rotation around y)
    fn rotate_right(&mut self, y: u32) -> u32 {
        let x = self.nodes[y as usize].left;
        let t2 = self.nodes[x as usize].right;
        self.nodes[x as usize].right = y;
        self.nodes[y as usize].left = t2;
        self.update_meta(y);
        self.update_meta(x);
        x
    }

    /// RR rotation (left rotation around x)
    fn rotate_left(&mut self, x: u32) -> u32 {
        let y = self.nodes[x as usize].right;
        let t2 = self.nodes[y as usize].left;
        self.nodes[y as usize].left = x;
        self.nodes[x as usize].right = t2;
        self.update_meta(x);
        self.update_meta(y);
        y
    }

    /// LR double rotation
    fn rotate_lr(&mut self, node: u32) -> u32 {
        let l = self.nodes[node as usize].left;
        self.nodes[node as usize].left = self.rotate_left(l);
        self.rotate_right(node)
    }

    /// RL double rotation
    fn rotate_rl(&mut self, node: u32) -> u32 {
        let r = self.nodes[node as usize].right;
        self.nodes[node as usize].right = self.rotate_right(r);
        self.rotate_left(node)
    }

    fn rebalance(&mut self, node: u32) -> u32 {
        self.update_meta(node);
        let bf = self.balance_factor(node);
        if bf > 1 {
            let l = self.nodes[node as usize].left;
            if self.balance_factor(l) < 0 {
                return self.rotate_lr(node);
            }
            return self.rotate_right(node);
        }
        if bf < -1 {
            let r = self.nodes[node as usize].right;
            if self.balance_factor(r) > 0 {
                return self.rotate_rl(node);
            }
            return self.rotate_left(node);
        }
        node
    }

    pub fn insert(&mut self, key: u32, val: u64) {
        self.root = self.insert_rec(self.root, key, val);
    }

    fn insert_rec(&mut self, node: u32, key: u32, val: u64) -> u32 {
        if node == NONE {
            return self.alloc_node(key, val);
        }
        let nk = self.nodes[node as usize].key;
        if key < nk {
            let l = self.nodes[node as usize].left;
            self.nodes[node as usize].left = self.insert_rec(l, key, val);
        } else if key > nk {
            let r = self.nodes[node as usize].right;
            self.nodes[node as usize].right = self.insert_rec(r, key, val);
        } else {
            self.nodes[node as usize].val = val;
            return node;
        }
        self.rebalance(node)
    }

    pub fn delete(&mut self, key: u32) {
        self.root = self.delete_rec(self.root, key);
    }

    fn delete_rec(&mut self, node: u32, key: u32) -> u32 {
        if node == NONE {
            return NONE;
        }
        let nk = self.nodes[node as usize].key;
        if key < nk {
            let l = self.nodes[node as usize].left;
            self.nodes[node as usize].left = self.delete_rec(l, key);
        } else if key > nk {
            let r = self.nodes[node as usize].right;
            self.nodes[node as usize].right = self.delete_rec(r, key);
        } else {
            let l = self.nodes[node as usize].left;
            let r = self.nodes[node as usize].right;
            if l == NONE || r == NONE {
                let child = if l != NONE { l } else { r };
                self.free_node(node);
                return child;
            }
            // Replace with inorder successor (leftmost in right subtree)
            let mut succ = r;
            while self.nodes[succ as usize].left != NONE {
                succ = self.nodes[succ as usize].left;
            }
            let sk = self.nodes[succ as usize].key;
            let sv = self.nodes[succ as usize].val;
            self.nodes[node as usize].key = sk;
            self.nodes[node as usize].val = sv;
            self.nodes[node as usize].right = self.delete_rec(r, sk);
        }
        self.rebalance(node)
    }

    pub fn find(&self, key: u32) -> Option<u64> {
        let mut cur = self.root;
        while cur != NONE {
            let n = &self.nodes[cur as usize];
            if key < n.key {
                cur = n.left;
            } else if key > n.key {
                cur = n.right;
            } else {
                return Some(n.val);
            }
        }
        None
    }

    /// Returns the (key, val) of the 0-indexed k-th smallest element.
    pub fn select_kth(&self, mut k: u32) -> Option<(u32, u64)> {
        let mut cur = self.root;
        while cur != NONE {
            let n = &self.nodes[cur as usize];
            let left_sz = self.nodes[n.left as usize].size;
            if k < left_sz {
                cur = n.left;
            } else if k == left_sz {
                return Some((n.key, n.val));
            } else {
                k -= left_sz + 1;
                cur = n.right;
            }
        }
        None
    }

    /// Returns the count of keys strictly less than `key`.
    pub fn rank(&self, key: u32) -> u32 {
        let mut cur = self.root;
        let mut r = 0u32;
        while cur != NONE {
            let n = &self.nodes[cur as usize];
            if key <= n.key {
                cur = n.left;
            } else {
                r += self.nodes[n.left as usize].size + 1;
                cur = n.right;
            }
        }
        r
    }

    pub fn range_count(&self, lo: u32, hi: u32) -> u32 {
        if lo > hi {
            return 0;
        }
        self.rank(hi.saturating_add(1)).saturating_sub(self.rank(lo))
    }

    pub fn verify_invariants(&self) -> bool {
        self.verify_node(self.root, None, None).is_some()
    }

    fn verify_node(&self, idx: u32, min_k: Option<u32>, max_k: Option<u32>) -> Option<(u8, u32)> {
        if idx == NONE {
            return Some((0, 0));
        }
        let n = &self.nodes[idx as usize];
        if let Some(lo) = min_k {
            if n.key <= lo {
                return None;
            }
        }
        if let Some(hi) = max_k {
            if n.key >= hi {
                return None;
            }
        }
        let (lh, ls) = self.verify_node(n.left, min_k, Some(n.key))?;
        let (rh, rs) = self.verify_node(n.right, Some(n.key), max_k)?;
        if (lh as i32 - rh as i32).abs() > 1 {
            return None;
        }
        let exp_h = 1 + if lh > rh { lh } else { rh };
        let exp_s = 1 + ls + rs;
        if n.height != exp_h || n.size != exp_s {
            return None;
        }
        Some((exp_h, exp_s))
    }

    pub fn digest_inorder(&self, out: &mut Vec<u64>) {
        self.inorder_rec(self.root, out);
    }

    fn inorder_rec(&self, idx: u32, out: &mut Vec<u64>) {
        if idx == NONE {
            return;
        }
        let n = self.nodes[idx as usize];
        self.inorder_rec(n.left, out);
        out.push(((n.key as u64) << 32) ^ n.val ^ ((n.height as u64) << 8) ^ (n.size as u64));
        self.inorder_rec(n.right, out);
    }
}
