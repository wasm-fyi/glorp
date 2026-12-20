use crate::addr::{Ipv6Addr, Ipv6Cidr};
use alloc::vec::Vec;

pub const NO_ROUTE: u32 = u32::MAX;

#[derive(Clone)]
pub struct RawNode {
    pub prefix_bitmap: u16,
    pub exact_bitmap: u16,
    pub child_bitmap: u16,
    pub internal_routes: [u32; 15],
    pub exact_routes: [u32; 16],
    pub children: [u32; 16],
}

impl RawNode {
    pub fn new() -> Self {
        Self {
            prefix_bitmap: 0,
            exact_bitmap: 0,
            child_bitmap: 0,
            internal_routes: [NO_ROUTE; 15],
            exact_routes: [NO_ROUTE; 16],
            children: [NO_ROUTE; 16],
        }
    }
}

#[derive(Clone)]
pub struct CompiledNode {
    pub branch_nib: u8,
    pub skip_nibbles: u8,
    pub shift: u8,
    pub skip_mask: u128,
    pub skip_val: u128,
    pub fallback_route: u32,
    pub prefix_bitmap: u16,
    pub child_bitmap: u16,
    pub leaf_bitmap: u16,
    pub slots: [u32; 16],
}

pub struct Stride4Trie {
    raw_nodes: Vec<RawNode>,
    compiled: Vec<CompiledNode>,
    pub stats_nodes_raw: usize,
    pub stats_nodes_compiled: usize,
    pub stats_leaf_pushed: usize,
    pub stats_skipped_edges: usize,
}

impl Stride4Trie {
    pub fn new() -> Self {
        let mut raw_nodes = Vec::with_capacity(2048);
        raw_nodes.push(RawNode::new());
        Self {
            raw_nodes,
            compiled: Vec::with_capacity(2048),
            stats_nodes_raw: 1,
            stats_nodes_compiled: 0,
            stats_leaf_pushed: 0,
            stats_skipped_edges: 0,
        }
    }

    pub fn insert(&mut self, cidr: Ipv6Cidr, route_id: u32) {
        let mut node_idx = 0usize;
        let mut depth: u8 = 0;

        loop {
            let rem = cidr.prefix_len - depth;
            if rem < 4 {
                let sub = if rem == 0 {
                    0usize
                } else {
                    let nib = cidr.network.nibble_at(depth / 4);
                    (nib >> (4 - rem)) as usize
                };
                let slot = ((1usize << rem) - 1) + sub;
                let node = &mut self.raw_nodes[node_idx];
                node.prefix_bitmap |= 1u16 << slot;
                node.internal_routes[slot] = route_id;
                return;
            }

            let nib = cidr.network.nibble_at(depth / 4) as usize;
            if rem == 4 {
                let node = &mut self.raw_nodes[node_idx];
                node.exact_bitmap |= 1u16 << nib;
                node.exact_routes[nib] = route_id;
                return;
            }

            let mut child = self.raw_nodes[node_idx].children[nib];
            if child == NO_ROUTE {
                let new_idx = self.raw_nodes.len() as u32;
                self.raw_nodes.push(RawNode::new());
                let node = &mut self.raw_nodes[node_idx];
                node.child_bitmap |= 1u16 << nib;
                node.children[nib] = new_idx;
                child = new_idx;
            }
            node_idx = child as usize;
            depth += 4;
        }
    }

    pub fn remove(&mut self, cidr: Ipv6Cidr) -> bool {
        let mut node_idx = 0usize;
        let mut depth: u8 = 0;

        loop {
            let rem = cidr.prefix_len - depth;
            if rem < 4 {
                let sub = if rem == 0 {
                    0usize
                } else {
                    let nib = cidr.network.nibble_at(depth / 4);
                    (nib >> (4 - rem)) as usize
                };
                let slot = ((1usize << rem) - 1) + sub;
                let node = &mut self.raw_nodes[node_idx];
                let existed = (node.prefix_bitmap & (1u16 << slot)) != 0;
                node.prefix_bitmap &= !(1u16 << slot);
                node.internal_routes[slot] = NO_ROUTE;
                return existed;
            }

            let nib = cidr.network.nibble_at(depth / 4) as usize;
            if rem == 4 {
                let node = &mut self.raw_nodes[node_idx];
                let existed = (node.exact_bitmap & (1u16 << nib)) != 0;
                node.exact_bitmap &= !(1u16 << nib);
                node.exact_routes[nib] = NO_ROUTE;
                return existed;
            }

            let child = self.raw_nodes[node_idx].children[nib];
            if child == NO_ROUTE {
                return false;
            }
            node_idx = child as usize;
            depth += 4;
        }
    }

    fn subtree_non_empty(&self, node_idx: usize) -> bool {
        let n = &self.raw_nodes[node_idx];
        if n.prefix_bitmap != 0 || n.exact_bitmap != 0 {
            return true;
        }
        let mut bm = n.child_bitmap;
        while bm != 0 {
            let tz = bm.trailing_zeros() as usize;
            bm &= bm - 1;
            let c = n.children[tz];
            if c != NO_ROUTE && self.subtree_non_empty(c as usize) {
                return true;
            }
        }
        false
    }

    /// Compile raw multibit trie into compressed leaf-pushed stride-4 nodes.
    pub fn compile_leaf_pushed(&mut self) {
        self.compiled.clear();
        self.stats_nodes_raw = self.raw_nodes.len();
        self.stats_leaf_pushed = 0;
        self.stats_skipped_edges = 0;

        if self.subtree_non_empty(0) {
            self.compile_node(0, 0, NO_ROUTE);
        }
        self.stats_nodes_compiled = self.compiled.len();
    }

    fn compile_node(&mut self, mut raw_idx: usize, start_nib: u8, inherited: u32) -> u32 {
        let mut cur_nib = start_nib;
        let mut skip_nibbles: u8 = 0;
        let mut skip_val: u128 = 0;

        // Path-compress single-child chains that have no internal or exact prefixes.
        loop {
            let n = &self.raw_nodes[raw_idx];
            if n.prefix_bitmap != 0 || n.exact_bitmap != 0 {
                break;
            }
            let mut active_count = 0u32;
            let mut only_nib = 0usize;
            let mut only_child = 0usize;
            let mut bm = n.child_bitmap;
            while bm != 0 {
                let tz = bm.trailing_zeros() as usize;
                bm &= bm - 1;
                let c = n.children[tz];
                if c != NO_ROUTE && self.subtree_non_empty(c as usize) {
                    active_count += 1;
                    only_nib = tz;
                    only_child = c as usize;
                    if active_count > 1 {
                        break;
                    }
                }
            }
            if active_count == 1 && cur_nib < 31 {
                skip_val = (skip_val << 4) | (only_nib as u128);
                skip_nibbles += 1;
                cur_nib += 1;
                raw_idx = only_child;
                self.stats_skipped_edges += 1;
            } else {
                break;
            }
        }

        let shift = if skip_nibbles == 0 {
            0u8
        } else {
            128u8 - (cur_nib * 4)
        };
        let skip_mask = if skip_nibbles == 0 {
            0u128
        } else {
            (1u128 << (skip_nibbles as u32 * 4)) - 1
        };

        let my_idx = self.compiled.len() as u32;
        self.compiled.push(CompiledNode {
            branch_nib: cur_nib,
            skip_nibbles,
            shift,
            skip_mask,
            skip_val,
            fallback_route: inherited,
            prefix_bitmap: self.raw_nodes[raw_idx].prefix_bitmap,
            child_bitmap: 0,
            leaf_bitmap: 0,
            slots: [NO_ROUTE; 16],
        });

        let raw_snap = self.raw_nodes[raw_idx].clone();

        for nib in 0..16usize {
            let best_local = if (raw_snap.exact_bitmap & (1u16 << nib)) != 0 {
                raw_snap.exact_routes[nib]
            } else if (raw_snap.prefix_bitmap & (1u16 << (7 + (nib >> 1)))) != 0 {
                raw_snap.internal_routes[7 + (nib >> 1)]
            } else if (raw_snap.prefix_bitmap & (1u16 << (3 + (nib >> 2)))) != 0 {
                raw_snap.internal_routes[3 + (nib >> 2)]
            } else if (raw_snap.prefix_bitmap & (1u16 << (1 + (nib >> 3)))) != 0 {
                raw_snap.internal_routes[1 + (nib >> 3)]
            } else if (raw_snap.prefix_bitmap & 1u16) != 0 {
                raw_snap.internal_routes[0]
            } else {
                inherited
            };

            let child_raw = raw_snap.children[nib];
            if child_raw != NO_ROUTE && cur_nib < 31 && self.subtree_non_empty(child_raw as usize) {
                let child_compiled = self.compile_node(child_raw as usize, cur_nib + 1, best_local);
                let cnode = &mut self.compiled[my_idx as usize];
                cnode.child_bitmap |= 1u16 << nib;
                cnode.slots[nib] = child_compiled;
            } else {
                let cnode = &mut self.compiled[my_idx as usize];
                cnode.slots[nib] = best_local;
                if best_local != NO_ROUTE {
                    cnode.leaf_bitmap |= 1u16 << nib;
                    self.stats_leaf_pushed += 1;
                }
            }
        }

        my_idx
    }

    #[inline]
    pub fn lookup(&self, addr: Ipv6Addr) -> u32 {
        if self.compiled.is_empty() {
            return NO_ROUTE;
        }
        let mut idx = 0usize;
        loop {
            let node = unsafe { self.compiled.get_unchecked(idx) };
            if node.skip_nibbles != 0 {
                let seg = (addr.0 >> node.shift) & node.skip_mask;
                if seg != node.skip_val {
                    return node.fallback_route;
                }
            }
            let nib = addr.nibble_at(node.branch_nib) as usize;
            let slot = node.slots[nib];
            if (node.child_bitmap & (1u16 << nib)) != 0 {
                idx = slot as usize;
            } else {
                return slot;
            }
        }
    }
}
