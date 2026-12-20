#![no_std]

extern crate alloc;

mod aggregator;
mod alloc_bump;
mod fields;
mod schema;
mod wire;

use alloc::vec::Vec;
use alloc_bump::reset_heap;
use core::panic::PanicInfo;
use wire::NetflowCollector;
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

fn push_u16(buf: &mut Vec<u8>, v: u16) {
    buf.extend_from_slice(&v.to_be_bytes());
}

fn push_u32(buf: &mut Vec<u8>, v: u32) {
    buf.extend_from_slice(&v.to_be_bytes());
}

fn push_u64(buf: &mut Vec<u8>, v: u64) {
    buf.extend_from_slice(&v.to_be_bytes());
}

fn build_v9_packet(source_id: u32, seq: u32, sets: &[(u16, &[u8])]) -> Vec<u8> {
    let mut pkt = Vec::with_capacity(256);
    push_u16(&mut pkt, 9);
    push_u16(&mut pkt, sets.len() as u16);
    push_u32(&mut pkt, 123456);
    push_u32(&mut pkt, 1734560000);
    push_u32(&mut pkt, seq);
    push_u32(&mut pkt, source_id);
    for &(id, body) in sets {
        let pad = (4 - (body.len() & 3)) & 3;
        let total = 4 + body.len() + pad;
        push_u16(&mut pkt, id);
        push_u16(&mut pkt, total as u16);
        pkt.extend_from_slice(body);
        for _ in 0..pad {
            pkt.push(0);
        }
    }
    pkt
}

fn build_ipfix_packet(obs_domain: u32, seq: u32, sets: &[(u16, &[u8])]) -> Vec<u8> {
    let mut pkt = Vec::with_capacity(256);
    push_u16(&mut pkt, 10);
    push_u16(&mut pkt, 0); // patched below
    push_u32(&mut pkt, 1734560000);
    push_u32(&mut pkt, seq);
    push_u32(&mut pkt, obs_domain);
    for &(id, body) in sets {
        let pad = (4 - (body.len() & 3)) & 3;
        let total = 4 + body.len() + pad;
        push_u16(&mut pkt, id);
        push_u16(&mut pkt, total as u16);
        pkt.extend_from_slice(body);
        for _ in 0..pad {
            pkt.push(0);
        }
    }
    let len_bytes = (pkt.len() as u16).to_be_bytes();
    pkt[2] = len_bytes[0];
    pkt[3] = len_bytes[1];
    pkt
}

fn verify_kat(hasher: &mut Xxh64) -> u64 {
    let mut col = NetflowCollector::new();

    // 1. Out-of-order NetFlow v9 data packet BEFORE template 256 arrives!
    // Template 256 layout: SrcIPv4(8:4), DstIPv4(12:4), SrcPort(7:2), DstPort(11:2), Proto(4:1), TcpFlags(6:1), InBytes(1:4), InPkts(2:4), SamplerId(48:2) => 24 bytes
    let mut data_body = Vec::new();
    push_u32(&mut data_body, 0xC0000201); // 192.0.2.1
    push_u32(&mut data_body, 0xC6336402); // 198.51.100.2
    push_u16(&mut data_body, 44321);
    push_u16(&mut data_body, 443);
    data_body.push(6); // TCP
    data_body.push(0x12); // SYN+ACK
    push_u32(&mut data_body, 1500);
    push_u32(&mut data_body, 10);
    push_u16(&mut data_body, 1); // SamplerId = 1

    let pkt_data_early = build_v9_packet(101, 1, &[(256, &data_body)]);
    if !col.process_packet(&pkt_data_early) {
        return 1;
    }
    if col.pending_queued != 1 || col.agg.total_records != 0 {
        return 2;
    }

    // 2. Options template (ID 260) setting SamplerId=1 -> Interval=100, plus Data record for options
    let mut opt_tpl = Vec::new();
    push_u16(&mut opt_tpl, 260);
    push_u16(&mut opt_tpl, 4); // scope length = 4 bytes (1 field)
    push_u16(&mut opt_tpl, 4); // option length = 4 bytes (1 field)
    push_u16(&mut opt_tpl, 48); // FlowSamplerId
    push_u16(&mut opt_tpl, 2);
    push_u16(&mut opt_tpl, 50); // FlowSamplerRandomInterval
    push_u16(&mut opt_tpl, 4);

    let mut opt_data = Vec::new();
    push_u16(&mut opt_data, 1); // sampler 1
    push_u32(&mut opt_data, 100); // 1:100 sampling

    let pkt_opt = build_v9_packet(101, 2, &[(1, &opt_tpl), (260, &opt_data)]);
    if !col.process_packet(&pkt_opt) || col.agg.total_options_records != 1 {
        return 3;
    }

    // 3. Now Template 256 arrives -> flushes the pending data flowset with 1:100 scaling!
    let mut tpl256 = Vec::new();
    push_u16(&mut tpl256, 256);
    push_u16(&mut tpl256, 9);
    for &(fid, flen) in &[
        (8u16, 4u16),
        (12, 4),
        (7, 2),
        (11, 2),
        (4, 1),
        (6, 1),
        (1, 4),
        (2, 4),
        (48, 2),
    ] {
        push_u16(&mut tpl256, fid);
        push_u16(&mut tpl256, flen);
    }
    let pkt_tpl = build_v9_packet(101, 3, &[(0, &tpl256)]);
    if !col.process_packet(&pkt_tpl) {
        return 4;
    }
    if col.pending_flushed != 1
        || col.agg.total_records != 1
        || col.agg.total_raw_bytes != 1500
        || col.agg.total_scaled_bytes != 150_000
    {
        return 5;
    }

    // 4. IPFIX Template 300 with Enterprise PEN field + Variable-length InterfaceName (IE 82, len 0xFFFF)
    let mut ipfix_tpl = Vec::new();
    push_u16(&mut ipfix_tpl, 300);
    push_u16(&mut ipfix_tpl, 5);
    push_u16(&mut ipfix_tpl, 27); // IPv6SrcAddr
    push_u16(&mut ipfix_tpl, 16);
    push_u16(&mut ipfix_tpl, 28); // IPv6DstAddr
    push_u16(&mut ipfix_tpl, 16);
    push_u16(&mut ipfix_tpl, 1); // InBytes
    push_u16(&mut ipfix_tpl, 8);
    push_u16(&mut ipfix_tpl, 82); // InterfaceName (varlen)
    push_u16(&mut ipfix_tpl, 0xFFFF);
    push_u16(&mut ipfix_tpl, 0x8000 | 99); // Enterprise IE 99
    push_u16(&mut ipfix_tpl, 4);
    push_u32(&mut ipfix_tpl, 32473); // PEN 32473

    let mut ipfix_data = Vec::new();
    ipfix_data.extend_from_slice(&0x2001_0db8_0000_0000_0000_0000_0000_0001u128.to_be_bytes());
    ipfix_data.extend_from_slice(&0x2001_0db8_0000_0000_0000_0000_0000_0002u128.to_be_bytes());
    push_u64(&mut ipfix_data, 8192);
    let ifname = b"xe-0/0/1";
    ipfix_data.push(ifname.len() as u8);
    ipfix_data.extend_from_slice(ifname);
    push_u32(&mut ipfix_data, 0xABCD1234);

    let pkt_ipfix = build_ipfix_packet(202, 1, &[(2, &ipfix_tpl), (300, &ipfix_data)]);
    if !col.process_packet(&pkt_ipfix) {
        return 6;
    }
    if col.agg.total_records != 2 || col.agg.total_raw_bytes != 1500 + 8192 {
        return 7;
    }

    hasher.update(&col.agg.total_scaled_bytes.to_le_bytes());
    hasher.update(&col.agg.varlen_digest_acc.to_le_bytes());
    0
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    reset_heap();

    let mut hasher = Xxh64::new(0x517C_C1B7_2722_0A95);
    let kat_err = verify_kat(&mut hasher);
    if kat_err != 0 {
        return 0xDEAD_0000 | kat_err;
    }

    let mut col = NetflowCollector::new();
    let mut rng = XorShift64::new(0x2026_1218_F10A_9009);

    // 4 exporters (obs domains), each with its own template & sampler schedule
    let domains: [u32; 4] = [1001, 1002, 2001, 2002];

    for (d_idx, &dom) in domains.iter().enumerate() {
        // Options template 256: FlowSamplerId(48:2), SamplingPacketInterval(305:4)
        let mut opt_tpl = Vec::new();
        push_u16(&mut opt_tpl, 256);
        if d_idx < 2 {
            // NetFlow v9
            push_u16(&mut opt_tpl, 4);
            push_u16(&mut opt_tpl, 4);
            push_u16(&mut opt_tpl, 48);
            push_u16(&mut opt_tpl, 2);
            push_u16(&mut opt_tpl, 305);
            push_u16(&mut opt_tpl, 4);
        } else {
            // IPFIX
            push_u16(&mut opt_tpl, 2);
            push_u16(&mut opt_tpl, 1);
            push_u16(&mut opt_tpl, 48);
            push_u16(&mut opt_tpl, 2);
            push_u16(&mut opt_tpl, 305);
            push_u16(&mut opt_tpl, 4);
        }

        let mut opt_data = Vec::new();
        push_u16(&mut opt_data, 1);
        push_u32(&mut opt_data, ((d_idx as u32) + 1) * 50);

        // Template 257: IPv4 flows (SrcIP, DstIP, SrcPort, DstPort, Proto, TcpFlags, SrcAs, DstAs, InBytes, InPkts, SamplerId, LastSwitched)
        let mut tpl257 = Vec::new();
        push_u16(&mut tpl257, 257);
        push_u16(&mut tpl257, 12);
        for &(fid, flen) in &[
            (8u16, 4u16),
            (12, 4),
            (7, 2),
            (11, 2),
            (4, 1),
            (6, 1),
            (16, 4),
            (17, 4),
            (1, 8),
            (2, 4),
            (48, 2),
            (21, 4),
        ] {
            push_u16(&mut tpl257, fid);
            push_u16(&mut tpl257, flen);
        }

        // Template 258: IPv6 flows with variable-length InterfaceName (for IPFIX) or fixed VLAN (for v9)
        let mut tpl258 = Vec::new();
        push_u16(&mut tpl258, 258);
        push_u16(&mut tpl258, 9);
        for &(fid, flen) in &[
            (27u16, 16u16),
            (28, 16),
            (7, 2),
            (11, 2),
            (4, 1),
            (16, 4),
            (17, 4),
            (1, 8),
            (if d_idx >= 2 { 82 } else { 58 }, if d_idx >= 2 { 0xFFFF } else { 2 }),
        ] {
            push_u16(&mut tpl258, fid);
            push_u16(&mut tpl258, flen);
        }

        let pkt = if d_idx < 2 {
            build_v9_packet(dom, 1, &[(1, &opt_tpl), (256, &opt_data), (0, &tpl257), (0, &tpl258)])
        } else {
            build_ipfix_packet(dom, 1, &[(3, &opt_tpl), (256, &opt_data), (2, &tpl257), (2, &tpl258)])
        };
        col.process_packet(&pkt);
    }

    // Stream 220 flow export packets (~12-20 flow records per packet -> ~3,500+ flow records),
    // including a dynamic schema redefinition of template 257 mid-stream!
    let ports: [u16; 8] = [80, 443, 22, 53, 8080, 3306, 9092, 179];
    let protos: [u8; 3] = [6, 17, 1];
    let ifnames: [&[u8]; 4] = [b"et-0/0/0", b"et-0/0/1", b"xe-1/2/3", b"ae0.100"];

    for p_idx in 0..220usize {
        let d_idx = p_idx & 3;
        let dom = domains[d_idx];

        // Mid-stream template 257 evolution at packet 110 for exporters 0 & 2:
        // reverses field order & adds SrcVlan(58) + SrcTos(5)
        if p_idx == 110 || p_idx == 112 {
            let mut tpl_new = Vec::new();
            push_u16(&mut tpl_new, 257);
            push_u16(&mut tpl_new, 13);
            for &(fid, flen) in &[
                (12u16, 4u16),
                (8, 4),
                (11, 2),
                (7, 2),
                (5, 1),
                (4, 1),
                (6, 1),
                (58, 2),
                (17, 4),
                (16, 4),
                (1, 8),
                (2, 4),
                (48, 2),
            ] {
                push_u16(&mut tpl_new, fid);
                push_u16(&mut tpl_new, flen);
            }
            let tpkt = if d_idx < 2 {
                build_v9_packet(dom, 999, &[(0, &tpl_new)])
            } else {
                build_ipfix_packet(dom, 999, &[(2, &tpl_new)])
            };
            col.process_packet(&tpkt);
        }

        let evolved = p_idx >= 112 && (d_idx == 0 || d_idx == 2);
        let use_v6 = (p_idx % 5) == 0;

        let mut body = Vec::with_capacity(512);
        let nrec = 14 + (p_idx % 5);

        for r in 0..nrec {
            let x = rng.next();
            let src_host = (x & 0x3FF) as u32;
            let dst_host = ((x >> 10) & 0x3FF) as u32;
            let sport = 1024 + (((x >> 20) & 0x3FF) as u16);
            let dport = ports[((x >> 30) as usize) & 7];
            let proto = protos[((x >> 33) as usize) % 3];
            let tcp_flags = if proto == 6 { ((x >> 36) & 0x3F) as u8 } else { 0 };
            let src_as = 64512 + (((x >> 42) & 0x1F) as u32);
            let dst_as = 65000 + (((x >> 47) & 0x1F) as u32);
            let bytes = 64 + ((x >> 52) & 0xFFFF);
            let pkts = 1 + (((x >> 60) & 0xF) as u32) + (r as u32 & 3);

            if use_v6 {
                let s6 = (0x2001_0db8u128 << 96) | (src_host as u128);
                let d6 = (0x2606_4700u128 << 96) | (dst_host as u128);
                body.extend_from_slice(&s6.to_be_bytes());
                body.extend_from_slice(&d6.to_be_bytes());
                push_u16(&mut body, sport);
                push_u16(&mut body, dport);
                body.push(proto);
                push_u32(&mut body, src_as);
                push_u32(&mut body, dst_as);
                push_u64(&mut body, bytes);
                if d_idx >= 2 {
                    let ifn = ifnames[r & 3];
                    body.push(ifn.len() as u8);
                    body.extend_from_slice(ifn);
                } else {
                    push_u16(&mut body, (100 + (r & 7)) as u16);
                }
            } else if evolved {
                push_u32(&mut body, 0xC6336400 | dst_host);
                push_u32(&mut body, 0xC0000200 | src_host);
                push_u16(&mut body, dport);
                push_u16(&mut body, sport);
                body.push(((x >> 35) & 0xFC) as u8);
                body.push(proto);
                body.push(tcp_flags);
                push_u16(&mut body, 400 + (r as u16 & 15));
                push_u32(&mut body, dst_as);
                push_u32(&mut body, src_as);
                push_u64(&mut body, bytes);
                push_u32(&mut body, pkts);
                push_u16(&mut body, 1);
            } else {
                push_u32(&mut body, 0xC0000200 | src_host);
                push_u32(&mut body, 0xC6336400 | dst_host);
                push_u16(&mut body, sport);
                push_u16(&mut body, dport);
                body.push(proto);
                body.push(tcp_flags);
                push_u32(&mut body, src_as);
                push_u32(&mut body, dst_as);
                push_u64(&mut body, bytes);
                push_u32(&mut body, pkts);
                push_u16(&mut body, 1);
                push_u32(&mut body, (p_idx as u32) * 1000 + r as u32);
            }
        }

        let tid = if use_v6 { 258 } else { 257 };
        let pkt = if d_idx < 2 {
            build_v9_packet(dom, (p_idx + 2) as u32, &[(tid, &body)])
        } else {
            build_ipfix_packet(dom, (p_idx + 2) as u32, &[(tid, &body)])
        };
        col.process_packet(&pkt);
    }

    hasher.update(&(col.cache.len() as u64).to_le_bytes());
    hasher.update(&(col.cache.updates as u64).to_le_bytes());
    hasher.update(&(col.cache.hits as u64).to_le_bytes());
    hasher.update(&(col.agg.flows.len() as u64).to_le_bytes());
    hasher.update(&(col.agg.as_matrix.len() as u64).to_le_bytes());
    hasher.update(&col.agg.total_records.to_le_bytes());
    hasher.update(&col.agg.total_raw_bytes.to_le_bytes());
    hasher.update(&col.agg.total_scaled_bytes.to_le_bytes());
    hasher.update(&col.agg.total_packets.to_le_bytes());
    hasher.update(&col.agg.varlen_digest_acc.to_le_bytes());
    for &c in &col.agg.tcp_flag_hist {
        hasher.update(&c.to_le_bytes());
    }
    hasher.update(&col.agg.proto_bytes[6].to_le_bytes());
    hasher.update(&col.agg.proto_bytes[17].to_le_bytes());
    hasher.update(&col.agg.proto_bytes[1].to_le_bytes());
    hasher.update(&(col.decode_errors as u64).to_le_bytes());

    hasher.digest()
}
