#![no_std]

extern crate alloc;

mod alloc_bump;
mod cidr;
mod forwarded;

use alloc::format;
use alloc_bump::reset_heap;
use cidr::Cidr;
use core::net::{IpAddr, Ipv4Addr, Ipv6Addr};
use core::panic::PanicInfo;
use forwarded::{parse_rfc7239_forwarded, parse_x_forwarded_for, resolve_client_ip, ProtoKind};
use xxhash_rust::xxh64::Xxh64;

extern "C" {
    fn glorp_abort() -> !;
}

#[inline(always)]
fn trap() -> ! { unsafe { glorp_abort() } }

#[panic_handler]
fn panic(_info: &PanicInfo) -> ! {
    trap()
}

fn build_trusted_cidrs() -> [Cidr; 6] {
    [
        Cidr::parse("10.0.0.0/8").unwrap(),
        Cidr::parse("172.16.0.0/12").unwrap(),
        Cidr::parse("192.168.0.0/16").unwrap(),
        Cidr::parse("103.21.244.0/22").unwrap(),
        Cidr::parse("2400:cb00::/32").unwrap(),
        Cidr::parse("fd00::/8").unwrap(),
    ]
}

fn verify_kats(trusted: &[Cidr]) -> bool {
    // 1. RFC 7239 §4 quoted IPv6 + port + proto + host, stripped behind trusted CDN + LB
    let h1 = r#"for=8.8.8.8, For="[2001:db8:cafe::17]:4711";proto=https;host="api.example.com", for=103.21.244.12;by=10.1.2.3;proto=http, for=10.20.30.40"#;
    let hops1 = match parse_rfc7239_forwarded(h1) {
        Some(h) => h,
        None => return false,
    };
    let r1 = resolve_client_ip(IpAddr::V4(Ipv4Addr::new(172, 16, 5, 9)), &hops1, trusted);
    if r1.client_ip != IpAddr::V6("2001:db8:cafe::17".parse::<Ipv6Addr>().unwrap()) {
        return false;
    }
    if r1.client_port != Some(4711) || r1.stripped_hops != 3 || r1.proto != Some(ProtoKind::Https) {
        return false;
    }

    // 2. Untrusted direct peer must NOT trust spoofed Forwarded header
    let r2 = resolve_client_ip(IpAddr::V4(Ipv4Addr::new(198, 51, 100, 99)), &hops1, trusted);
    if r2.client_ip != IpAddr::V4(Ipv4Addr::new(198, 51, 100, 99)) || r2.stripped_hops != 0 {
        return false;
    }

    // 3. Obfuscated node "_gazonk" stops stripping
    let h3 = r#"for="_gazonk", for=10.0.0.5"#;
    let hops3 = match parse_rfc7239_forwarded(h3) {
        Some(h) => h,
        None => return false,
    };
    let r3 = resolve_client_ip(IpAddr::V4(Ipv4Addr::new(10, 0, 0, 2)), &hops3, trusted);
    if r3.client_ip != IpAddr::V4(Ipv4Addr::new(10, 0, 0, 2)) || r3.stripped_hops != 2 {
        return false;
    }

    // 4. IPv4-mapped IPv6 address normalization (::ffff:10.5.5.5 is trusted)
    let xff = "198.51.100.42, ::ffff:10.5.5.5, fd00::1234";
    let hops4 = parse_x_forwarded_for(xff);
    let r4 = resolve_client_ip(IpAddr::V4(Ipv4Addr::new(192, 168, 1, 10)), &hops4, trusted);
    if r4.client_ip != IpAddr::V4(Ipv4Addr::new(198, 51, 100, 42)) || r4.stripped_hops != 3 {
        return false;
    }

    true
}

fn hash_ip(hasher: &mut Xxh64, ip: IpAddr) {
    match ip {
        IpAddr::V4(v4) => {
            hasher.update(&[4]);
            hasher.update(&v4.octets());
        }
        IpAddr::V6(v6) => {
            hasher.update(&[6]);
            hasher.update(&v6.octets());
        }
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let trusted = build_trusted_cidrs();
    if !verify_kats(&trusted) {
        return 0xDEAD_0001;
    }

    let mut hasher = Xxh64::new(0x9e37_79b9_7f4a_7c15);

    for i in 0u32..120 {
        let spoof_a = 1 + (i % 190);
        let spoof_b = 10 + ((i * 7) % 200);
        let client_v4_last = 2 + ((i * 13) % 250);
        let cdn_oct = 1 + (i % 250);
        let lb_oct = 2 + ((i * 3) % 250);
        let port = 10000 + (i * 97) % 50000;

        let header = match i % 4 {
            0 => format!(
                r#"for="{}.{}.1.9";proto=http, for=198.51.100.{}:{};proto=https;host="edge-{}.example.com", for=103.21.244.{};by=10.0.1.{}, for=172.16.4.{}"#,
                spoof_a, spoof_b, client_v4_last, port, i % 5, cdn_oct, lb_oct, lb_oct
            ),
            1 => format!(
                r#"For="[2001:db8:{:x}::1]:{}";proto=https;host="v6.cdn.net", for="[2400:cb00:2048::{:x}]", for=fd00::10:{:x}"#,
                i + 10, port, cdn_oct, lb_oct
            ),
            2 => format!(
                r#"for=203.0.113.{}, for=_hidden, for=10.42.{}.1"#,
                client_v4_last, lb_oct
            ),
            _ => format!(
                r#"203.0.113.{}:{}, 103.21.244.{}, ::ffff:10.8.0.{}, fd00::{:x}"#,
                client_v4_last, port, cdn_oct, lb_oct, i
            ),
        };

        let peer = if i % 11 == 0 {
            IpAddr::V4(Ipv4Addr::new(198, 51, 100, (client_v4_last & 0xfe) as u8))
        } else if i % 3 == 0 {
            IpAddr::V6(Ipv6Addr::new(0xfd00, 0, 0, 0, 0, 0, 1, lb_oct as u16))
        } else {
            IpAddr::V4(Ipv4Addr::new(10, 0, (i % 8) as u8, lb_oct as u8))
        };

        let hops = if i % 4 == 3 {
            parse_x_forwarded_for(&header)
        } else {
            parse_rfc7239_forwarded(&header).unwrap_or_default()
        };

        let resolved = resolve_client_ip(peer, &hops, &trusted);
        hash_ip(&mut hasher, resolved.client_ip);
        hasher.update(&[resolved.stripped_hops]);
        hasher.update(&resolved.client_port.unwrap_or(0).to_le_bytes());
        hasher.update(&resolved.host_hash.to_le_bytes());
        let proto_byte = match resolved.proto {
            Some(ProtoKind::Https) => 2,
            Some(ProtoKind::Http) => 1,
            Some(ProtoKind::Other) => 3,
            None => 0,
        };
        hasher.update(&[proto_byte]);
    }

    hasher.digest()
}
