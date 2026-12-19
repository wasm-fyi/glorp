#![no_std]

extern crate alloc;

mod addr;
mod alloc_bump;
mod bgp_rib;
mod trie;

use addr::{BgpOrigin, Ipv6Addr, Ipv6Cidr, RouteFlags};
use alloc::vec::Vec;
use alloc_bump::reset_heap;
use bgp_rib::{make_route, BgpRib};
use core::panic::PanicInfo;
use xxhash_rust::xxh64::Xxh64;

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    core::arch::wasm32::unreachable()
}

struct XorShift64 {
    s: u64,
}

impl XorShift64 {
    fn new(seed: u64) -> Self {
        Self { s: seed }
    }
    #[inline]
    fn next(&mut self) -> u64 {
        let mut x = self.s;
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        self.s = x;
        x
    }
}

fn reference_lpm(prefixes: &[(Ipv6Cidr, u32)], addr: Ipv6Addr) -> Option<u32> {
    let mut best: Option<(u8, u32)> = None;
    for &(cidr, id) in prefixes {
        if cidr.matches(addr) {
            match best {
                None => best = Some((cidr.prefix_len, id)),
                Some((blen, _)) if cidr.prefix_len >= blen => best = Some((cidr.prefix_len, id)),
                _ => {}
            }
        }
    }
    best.map(|x| x.1)
}

fn verify_kat(hasher: &mut Xxh64) -> u64 {
    // 1. RFC 5952 & IPv4-mapped IPv6 parser KATs
    let a1 = match Ipv6Addr::parse("2001:db8::1") {
        Some(a) => a,
        None => return 1,
    };
    let a2 = match Ipv6Addr::parse("2001:0db8:0000:0000:0000:0000:0000:0001") {
        Some(a) => a,
        None => return 2,
    };
    if a1 != a2 {
        return 3;
    }
    let mapped = match Ipv6Addr::parse("::ffff:192.0.2.128") {
        Some(a) => a,
        None => return 4,
    };
    if mapped.0 != 0x0000_ffff_c000_0280u128 {
        return 5;
    }

    // 2. Non-nibble-aligned & overlapping prefix LPM equivalence against brute-force reference
    let mut rib = BgpRib::new();
    let mut ref_table: Vec<(Ipv6Cidr, u32)> = Vec::new();

    let test_specs: [(&str, u32, u32, u16, bool); 14] = [
        ("::/0", 65000, 65000, 1, false),
        ("2000::/3", 65001, 65001, 2, false),
        ("2001:db8::/32", 65010, 65002, 3, false),
        ("2001:db8::/33", 65011, 65002, 4, false),
        ("2001:db8:4000::/34", 65012, 65003, 5, false),
        ("2001:db8:6000::/35", 65013, 65003, 6, false),
        ("2001:db8:8000::/33", 65014, 65004, 7, false),
        ("2001:db8:abcd::/48", 65020, 65005, 8, false),
        ("2001:db8:abcd:ef00::/56", 65021, 65005, 9, false),
        ("2001:db8:abcd:ef12::/64", 65022, 65005, 10, false),
        ("2001:db8:abcd:ef12::1/128", 65099, 65009, 11, false),
        ("2001:db8:ffff::/48", 65030, 65006, 12, true),
        ("2001:db8:ffff:1::/64", 65031, 65006, 0, false),
        ("fe80::/10", 65050, 65050, 13, false),
    ];

    for &(cidr_s, oas, nhas, eif, is_rec) in &test_specs {
        let cidr = match Ipv6Cidr::parse(cidr_s) {
            Some(c) => c,
            None => return 6,
        };
        let nh = if is_rec {
            Ipv6Addr::parse("2001:db8:abcd:ef12::1").unwrap()
        } else {
            Ipv6Addr::UNSPECIFIED
        };
        let flags = if is_rec {
            RouteFlags::ACTIVE | RouteFlags::RECURSIVE
        } else {
            RouteFlags::ACTIVE | RouteFlags::CONNECTED
        };
        let rid = rib.install_route(make_route(
            cidr,
            nh,
            oas,
            nhas,
            100,
            10,
            &[nhas, oas],
            BgpOrigin::Igp,
            eif,
            flags,
        ));
        ref_table.push((cidr, rid));
    }

    rib.compile();

    let probes = [
        "1000::1",
        "2001:db8::5",
        "2001:db8:3fff::1",
        "2001:db8:4000::1",
        "2001:db8:6000::1",
        "2001:db8:7fff:ffff::1",
        "2001:db8:8000::1",
        "2001:db8:abcd::42",
        "2001:db8:abcd:ef00::42",
        "2001:db8:abcd:ef12::2",
        "2001:db8:abcd:ef12::1",
        "2001:db8:ffff::99",
        "2001:db8:ffff:1::99",
        "fe80::dead:beef",
        "ff02::1",
    ];

    for (idx, &ps) in probes.iter().enumerate() {
        let addr = Ipv6Addr::parse(ps).unwrap();
        let got = rib.lookup_direct(addr);
        let exp = reference_lpm(&ref_table, addr);
        if got != exp {
            return 100 + idx as u64;
        }
        hasher.update(&got.unwrap_or(u32::MAX).to_le_bytes());
    }

    // Verify recursive nexthop resolution: 2001:db8:ffff::99 -> nh 2001:db8:abcd:ef12::1 -> eif 11, as 65009
    let rec_res = match rib.resolve_nexthop(Ipv6Addr::parse("2001:db8:ffff::99").unwrap()) {
        Some(r) => r,
        None => return 20,
    };
    if rec_res.resolved_as != 65009 || rec_res.egress_if != 11 || rec_res.hops != 2 {
        return 21;
    }

    // Verify withdrawal fallback: withdraw /128 host route -> falls back to /64
    let host_cidr = Ipv6Cidr::parse("2001:db8:abcd:ef12::1/128").unwrap();
    if !rib.withdraw_prefix(host_cidr) {
        return 22;
    }
    rib.compile();
    let after_w = rib.resolve_nexthop(Ipv6Addr::parse("2001:db8:ffff::99").unwrap()).unwrap();
    if after_w.resolved_as != 65005 || after_w.egress_if != 10 {
        return 23;
    }

    0
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let mut hasher = Xxh64::new(0x9E37_79B9_7F4A_7C15);
    let kat_err = verify_kat(&mut hasher);
    if kat_err != 0 {
        return 0xDEAD_0000 | kat_err;
    }

    let mut rib = BgpRib::new();
    let mut rng = XorShift64::new(0xCAFE_BABE_1234_5678);

    // 1. Install default & broad regional RIR aggregates
    rib.install_route(make_route(
        Ipv6Cidr::new(Ipv6Addr::UNSPECIFIED, 0),
        Ipv6Addr::UNSPECIFIED,
        64512,
        64512,
        100,
        0,
        &[64512],
        BgpOrigin::Igp,
        1,
        RouteFlags::ACTIVE | RouteFlags::CONNECTED,
    ));

    let rir_bases: [u16; 8] = [0x2001, 0x2400, 0x2600, 0x2800, 0x2a00, 0x2c00, 0x2003, 0x2606];
    for (idx, &base) in rir_bases.iter().enumerate() {
        let addr = Ipv6Addr::from_segments([base, 0, 0, 0, 0, 0, 0, 0]);
        rib.install_route(make_route(
            Ipv6Cidr::new(addr, 12),
            Ipv6Addr::UNSPECIFIED,
            174 + (idx as u32) * 100,
            174 + (idx as u32) * 100,
            150,
            5,
            &[174 + (idx as u32) * 100],
            BgpOrigin::Igp,
            (idx + 2) as u16,
            RouteFlags::ACTIVE | RouteFlags::CONNECTED,
        ));
    }

    // 2. Install 32 IGP PE loopback /128 anchors for recursive BGP nexthop resolution
    let mut pe_loopbacks = [Ipv6Addr::UNSPECIFIED; 32];
    for i in 0..32usize {
        let lb = Ipv6Addr::from_segments([0x2001, 0x0db8, 0xff00, 0, 0, 0, 0, (i as u16) + 1]);
        pe_loopbacks[i] = lb;
        rib.install_route(make_route(
            Ipv6Cidr::new(lb, 128),
            Ipv6Addr::UNSPECIFIED,
            65100,
            65200 + (i as u32),
            200,
            0,
            &[65200 + (i as u32)],
            BgpOrigin::Igp,
            (10 + (i % 16)) as u16,
            RouteFlags::ACTIVE | RouteFlags::CONNECTED | RouteFlags::RPKI_VALID,
        ));
    }

    // 3. Populate 4,000 realistic IPv6 BGP prefixes across /19../64 and /128 with multi-peer best-path
    const PLENS: [u8; 10] = [19, 24, 29, 32, 35, 36, 44, 48, 56, 64];
    let mut installed_cidrs: Vec<Ipv6Cidr> = Vec::with_capacity(4000);

    for i in 0..4000usize {
        let r1 = rng.next();
        let r2 = rng.next();
        let rir = rir_bases[(r1 as usize) & 7];
        let seg1 = ((r1 >> 16) as u16) & 0x3fff;
        let seg2 = (r1 >> 32) as u16;
        let seg3 = (r1 >> 48) as u16;
        let seg4 = r2 as u16;
        let raw_addr = Ipv6Addr::from_segments([rir, seg1, seg2, seg3, seg4, 0, 0, 0]);
        let plen = if i % 40 == 0 {
            128
        } else {
            PLENS[(r2 as usize >> 16) % PLENS.len()]
        };
        let cidr = Ipv6Cidr::new(raw_addr, plen);

        // Two competing BGP peers for every 4th prefix to exercise best-path selection
        let pe_idx_a = ((r2 >> 24) as usize) & 31;
        let route_a = make_route(
            cidr,
            pe_loopbacks[pe_idx_a],
            10000 + (i as u32),
            65200 + (pe_idx_a as u32),
            100 + ((r2 >> 32) as u32 % 50),
            ((r2 >> 40) as u32) & 0xFF,
            &[65200 + (pe_idx_a as u32), 3356, 10000 + (i as u32)],
            BgpOrigin::Igp,
            0,
            RouteFlags::ACTIVE | RouteFlags::RECURSIVE | RouteFlags::RPKI_VALID,
        );
        let id_a = rib.routes.len() as u32;
        rib.routes.push(route_a);

        if i & 3 == 0 {
            let pe_idx_b = (pe_idx_a + 7) & 31;
            let route_b = make_route(
                cidr,
                pe_loopbacks[pe_idx_b],
                10000 + (i as u32),
                65200 + (pe_idx_b as u32),
                100 + ((r2 >> 48) as u32 % 50),
                ((r2 >> 56) as u32) & 0xFF,
                &[65200 + (pe_idx_b as u32), 10000 + (i as u32)],
                BgpOrigin::Egp,
                0,
                RouteFlags::ACTIVE | RouteFlags::RECURSIVE,
            );
            let id_b = rib.routes.len() as u32;
            rib.routes.push(route_b);
            rib.update_best_for_prefix(&[id_a, id_b]);
        } else {
            rib.update_best_for_prefix(&[id_a]);
        }
        installed_cidrs.push(cidr);
    }

    rib.compile();
    hasher.update(&(rib.trie.stats_nodes_raw as u64).to_le_bytes());
    hasher.update(&(rib.trie.stats_nodes_compiled as u64).to_le_bytes());
    hasher.update(&(rib.trie.stats_leaf_pushed as u64).to_le_bytes());
    hasher.update(&(rib.trie.stats_skipped_edges as u64).to_le_bytes());

    // 4. First lookup sweep: 15,000 packet lookups with AS-nexthop resolution
    let mut hits: u64 = 0;
    let mut total_plen: u64 = 0;
    let mut total_hops: u64 = 0;
    let mut xor_as: u64 = 0;

    for q in 0..15000usize {
        let dst = if q % 5 == 0 {
            // Probe near an installed prefix with random host bits
            let base = installed_cidrs[(q * 73) % installed_cidrs.len()].network;
            let host_mask = rng.next() as u128;
            Ipv6Addr(base.0 ^ (host_mask & 0xFFFF_FFFF_FFFFu128))
        } else {
            let r1 = rng.next();
            let r2 = rng.next();
            let rir = rir_bases[(r1 as usize) & 7];
            Ipv6Addr::from_segments([
                rir,
                (r1 >> 16) as u16 & 0x3fff,
                (r1 >> 32) as u16,
                (r1 >> 48) as u16,
                r2 as u16,
                (r2 >> 16) as u16,
                (r2 >> 32) as u16,
                (r2 >> 48) as u16,
            ])
        };

        if let Some(res) = rib.resolve_nexthop(dst) {
            hits += 1;
            total_plen += res.matched_prefix_len as u64;
            total_hops += res.hops as u64;
            xor_as = xor_as.wrapping_mul(131).wrapping_add(
                (res.resolved_as as u64)
                    ^ ((res.origin_as as u64) << 16)
                    ^ ((res.egress_if as u64) << 32)
                    ^ ((res.matched_prefix_len as u64) << 48),
            );
        }
    }

    // 5. BGP Churn: withdraw 500 prefixes, insert 300 more specific /48 & /64 blackhole/ECMP routes, recompile
    for k in (0..2000).step_by(4) {
        rib.withdraw_prefix(installed_cidrs[k]);
    }
    for j in 0..300usize {
        let base = installed_cidrs[(j * 11) % installed_cidrs.len()].network;
        let fine_cidr = Ipv6Cidr::new(Ipv6Addr(base.0 | ((j as u128) << 64)), 64);
        let flags = if j % 17 == 0 {
            RouteFlags::ACTIVE | RouteFlags::BLACKHOLE
        } else {
            RouteFlags::ACTIVE | RouteFlags::RECURSIVE
        };
        let pe = (j * 5) & 31;
        rib.install_route(make_route(
            fine_cidr,
            pe_loopbacks[pe],
            70000 + (j as u32),
            65200 + (pe as u32),
            220,
            0,
            &[65200 + (pe as u32), 70000 + (j as u32)],
            BgpOrigin::Igp,
            99,
            flags,
        ));
    }
    rib.compile();

    // 6. Second lookup sweep: 15,000 more lookups post-churn
    for q in 0..15000usize {
        let base = installed_cidrs[(q * 37) % installed_cidrs.len()].network;
        let tweak = ((rng.next() & 0xFFFF) as u128) << 64 | (rng.next() & 0xFFFF) as u128;
        let dst = Ipv6Addr(base.0 ^ tweak);
        if let Some(res) = rib.resolve_nexthop(dst) {
            hits += 1;
            total_plen += res.matched_prefix_len as u64;
            total_hops += res.hops as u64;
            xor_as = xor_as.wrapping_mul(131).wrapping_add(
                (res.resolved_as as u64)
                    ^ ((res.egress_if as u64) << 20)
                    ^ (if res.blackholed { 0xA55A } else { 0 }),
            );
        }
    }

    hasher.update(&hits.to_le_bytes());
    hasher.update(&total_plen.to_le_bytes());
    hasher.update(&total_hops.to_le_bytes());
    hasher.update(&xor_as.to_le_bytes());
    hasher.update(&(rib.trie.stats_nodes_compiled as u64).to_le_bytes());
    hasher.digest()
}
