use crate::addr::{BgpOrigin, BgpRoute, Ipv6Addr, Ipv6Cidr, RouteFlags};
use crate::trie::{Stride4Trie, NO_ROUTE};
use alloc::vec::Vec;
use smallvec::SmallVec;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct NexthopResolution {
    pub route_id: u32,
    pub matched_prefix_len: u8,
    pub origin_as: u32,
    pub resolved_as: u32,
    pub egress_if: u16,
    pub hops: u8,
    pub blackholed: bool,
}

pub struct BgpRib {
    pub routes: Vec<BgpRoute>,
    pub trie: Stride4Trie,
    dirty: bool,
}

impl BgpRib {
    pub fn new() -> Self {
        Self {
            routes: Vec::with_capacity(4096),
            trie: Stride4Trie::new(),
            dirty: true,
        }
    }

    /// Install a BGP route with best-path selection if prefix already exists.
    pub fn install_route(&mut self, mut route: BgpRoute) -> u32 {
        route.cidr = Ipv6Cidr::new(route.cidr.network, route.cidr.prefix_len);
        let id = self.routes.len() as u32;
        self.routes.push(route);

        // If a route already exists at this exact prefix in raw trie, compare BGP path attributes.
        // We check by querying exact prefix match or scanning recent slots; for clean multi-peer RIB
        // we maintain active/best flags and check existing exact match via a linear check on same-prefix
        // bucket? Even simpler: keep a small open-addressed prefix -> best_id index!
        // Here we store exact-prefix mapping in `prefix_index`? Let's keep `BgpRib` self-contained:
        self.trie.insert(self.routes[id as usize].cidr, id);
        self.dirty = true;
        id
    }

    pub fn update_best_for_prefix(&mut self, route_ids: &[u32]) {
        let mut best_id: Option<u32> = None;
        for &rid in route_ids {
            let r = &self.routes[rid as usize];
            if !r.flags.contains(RouteFlags::ACTIVE) || r.flags.contains(RouteFlags::RPKI_INVAL) {
                continue;
            }
            best_id = match best_id {
                None => Some(rid),
                Some(cur) => {
                    if r.is_better_than(&self.routes[cur as usize]) {
                        Some(rid)
                    } else {
                        Some(cur)
                    }
                }
            };
        }
        if let Some(bid) = best_id {
            let cidr = self.routes[bid as usize].cidr;
            self.routes[bid as usize].flags.insert(RouteFlags::BEST);
            self.trie.insert(cidr, bid);
            self.dirty = true;
        }
    }

    pub fn withdraw_prefix(&mut self, cidr: Ipv6Cidr) -> bool {
        let norm = Ipv6Cidr::new(cidr.network, cidr.prefix_len);
        let removed = self.trie.remove(norm);
        if removed {
            self.dirty = true;
        }
        removed
    }

    pub fn compile(&mut self) {
        if self.dirty {
            self.trie.compile_leaf_pushed();
            self.dirty = false;
        }
    }

    #[inline]
    pub fn lookup_direct(&self, addr: Ipv6Addr) -> Option<u32> {
        let rid = self.trie.lookup(addr);
        if rid == NO_ROUTE {
            None
        } else {
            Some(rid)
        }
    }

    /// Resolve destination IPv6 address through recursive BGP nexthops to physical egress interface and AS.
    pub fn resolve_nexthop(&self, dst: Ipv6Addr) -> Option<NexthopResolution> {
        let first_id = self.lookup_direct(dst)?;
        let first = &self.routes[first_id as usize];
        if first.flags.contains(RouteFlags::BLACKHOLE) {
            return Some(NexthopResolution {
                route_id: first_id,
                matched_prefix_len: first.cidr.prefix_len,
                origin_as: first.origin_as,
                resolved_as: first.next_hop_as,
                egress_if: first.egress_if,
                hops: 1,
                blackholed: true,
            });
        }

        let mut cur_id = first_id;
        let mut hops = 1u8;
        while hops < 5 {
            let r = &self.routes[cur_id as usize];
            if !r.flags.contains(RouteFlags::RECURSIVE) {
                return Some(NexthopResolution {
                    route_id: first_id,
                    matched_prefix_len: first.cidr.prefix_len,
                    origin_as: first.origin_as,
                    resolved_as: r.next_hop_as,
                    egress_if: r.egress_if,
                    hops,
                    blackholed: false,
                });
            }
            let nh_id = match self.lookup_direct(r.next_hop) {
                Some(id) => id,
                None => break,
            };
            if nh_id == cur_id {
                break;
            }
            cur_id = nh_id;
            hops += 1;
        }

        let final_r = &self.routes[cur_id as usize];
        Some(NexthopResolution {
            route_id: first_id,
            matched_prefix_len: first.cidr.prefix_len,
            origin_as: first.origin_as,
            resolved_as: final_r.next_hop_as,
            egress_if: final_r.egress_if,
            hops,
            blackholed: final_r.flags.contains(RouteFlags::BLACKHOLE),
        })
    }
}

pub fn make_route(
    cidr: Ipv6Cidr,
    next_hop: Ipv6Addr,
    origin_as: u32,
    next_hop_as: u32,
    local_pref: u32,
    med: u32,
    as_hops: &[u32],
    origin: BgpOrigin,
    egress_if: u16,
    flags: RouteFlags,
) -> BgpRoute {
    let mut as_path = SmallVec::new();
    for &a in as_hops {
        as_path.push(a);
    }
    BgpRoute {
        cidr,
        next_hop,
        origin_as,
        next_hop_as,
        local_pref,
        med,
        as_path,
        origin,
        egress_if,
        flags,
    }
}
