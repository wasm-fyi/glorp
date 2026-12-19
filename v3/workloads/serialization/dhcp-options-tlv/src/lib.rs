mod dhcp;

use dhcp::{
    decode_dhcp_packet, dhcp_exn_fault_digest, dhcp_exn_reset, encode_dhcp_packet,
    ClasslessRoute, DhcpError, DhcpOption, DhcpPacket, Option82Sub,
};
use xxhash_rust::xxh64::xxh64;

fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

fn fnv_mix(h: u64, v: u64) -> u64 {
    (h ^ v).wrapping_mul(1099511628211)
}

fn build_dhcp_exchange(seq: u32, rng: &mut u64) -> DhcpPacket {
    let r1 = splitmix64(rng);
    let is_reply = (seq & 1) == 1;
    let mut chaddr = [0u8; 16];
    chaddr[0] = 0x02;
    chaddr[1] = 0x42;
    chaddr[2] = (seq & 0xFF) as u8;
    chaddr[3] = ((r1 >> 8) & 0xFF) as u8;
    chaddr[4] = ((r1 >> 16) & 0xFF) as u8;
    chaddr[5] = ((r1 >> 24) & 0xFF) as u8;

    let mut client_id = vec![0x01u8];
    client_id.extend_from_slice(&chaddr[..6]);

    let sub_circuit = format!("eth0/1/{}:{}", (seq % 48) + 1, 100 + (seq % 10));
    let relay_opt82 = DhcpOption::RelayAgentInfo(vec![
        Option82Sub {
            sub_code: 1,
            data: sub_circuit.into_bytes(),
        },
        Option82Sub {
            sub_code: 2,
            data: vec![0xAA, 0xBB, 0xCC, (seq & 0xFF) as u8],
        },
        Option82Sub {
            sub_code: 5,
            data: vec![10, 20, (seq & 0xFF) as u8, 1],
        },
    ]);

    if !is_reply {
        // Relayed DISCOVER / REQUEST with Option 82 + RFC 3396 long vendor option
        let long_vendor = vec![(seq & 0x7F) as u8; 310];
        DhcpPacket {
            op: 1,
            htype: 1,
            hlen: 6,
            hops: 1,
            xid: 0x5A00_0000 | seq,
            secs: (seq * 2) as u16,
            flags: 0x8000,
            ciaddr: [0; 4],
            yiaddr: [0; 4],
            siaddr: [0; 4],
            giaddr: [10, 20, (seq & 0xFF) as u8, 1],
            chaddr,
            sname: [0; 64],
            file: [0; 128],
            options: vec![
                DhcpOption::MsgType(if (seq & 2) == 0 { 1 } else { 3 }),
                DhcpOption::ClientId(client_id),
                DhcpOption::RequestedIp([10, 20, (seq & 0xFF) as u8, 42]),
                DhcpOption::HostName(format!("edge-host-{:03}", seq)),
                DhcpOption::MaxMsgSize(1500),
                DhcpOption::ParamReqList(vec![1, 3, 6, 15, 28, 51, 58, 59, 121]),
                relay_opt82,
                DhcpOption::VendorRaw(224, long_vendor),
            ],
            file_options: Vec::new(),
            sname_options: Vec::new(),
        }
    } else {
        // OFFER / ACK using RFC 2131 Option 52 Overload (both file=1 and sname=2!)
        DhcpPacket {
            op: 2,
            htype: 1,
            hlen: 6,
            hops: 1,
            xid: 0x5A00_0000 | (seq - 1),
            secs: 0,
            flags: 0x8000,
            ciaddr: [0; 4],
            yiaddr: [10, 20, (seq & 0xFF) as u8, 42],
            siaddr: [10, 20, 0, 2],
            giaddr: [10, 20, (seq & 0xFF) as u8, 1],
            chaddr,
            sname: [0; 64],
            file: [0; 128],
            options: vec![
                DhcpOption::Overload(3),
                DhcpOption::MsgType(if (seq & 2) == 0 { 2 } else { 5 }),
                DhcpOption::ServerId([10, 20, 0, 2]),
                DhcpOption::LeaseTime(86400),
                DhcpOption::SubnetMask([255, 255, 255, 0]),
                DhcpOption::Routers(vec![[10, 20, (seq & 0xFF) as u8, 1]]),
                DhcpOption::DnsServers(vec![[1, 1, 1, 1], [9, 9, 9, 9]]),
                relay_opt82,
            ],
            file_options: vec![DhcpOption::ClasslessRoutes(vec![
                ClasslessRoute {
                    prefix_len: 24,
                    net: [192, 168, 100, 0],
                    router: [10, 20, (seq & 0xFF) as u8, 254],
                },
                ClasslessRoute {
                    prefix_len: 16,
                    net: [172, 16, 0, 0],
                    router: [10, 20, 0, 254],
                },
            ])],
            sname_options: vec![DhcpOption::HostName(format!("dhcp-srv-{}.lan", seq))],
        }
    }
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    unsafe { dhcp_exn_reset() };

    let mut rng = 0x4448_4350_544C_5634u64;
    let mut acc = 14695981039346656037u64;

    for i in 0..80u32 {
        let pkt = build_dhcp_exchange(i, &mut rng);
        let wire1 = match encode_dhcp_packet(&pkt) {
            Ok(w) => w,
            Err(_) => return 0xDEAD0000 | (i as u64),
        };
        let dec = match decode_dhcp_packet(&wire1) {
            Ok(d) => d,
            Err(_) => return 0xDEAD1000 | (i as u64),
        };
        // Compare core fields + decoded options (ignoring raw sname/file bytes when overloaded)
        if dec.op != pkt.op
            || dec.xid != pkt.xid
            || dec.yiaddr != pkt.yiaddr
            || dec.options != pkt.options
            || dec.file_options != pkt.file_options
            || dec.sname_options != pkt.sname_options
        {
            return 0xDEAD2000 | (i as u64);
        }
        let wire2 = match encode_dhcp_packet(&dec) {
            Ok(w) => w,
            Err(_) => return 0xDEAD3000 | (i as u64),
        };
        if wire1 != wire2 {
            return 0xDEAD4000 | (i as u64);
        }
        acc = fnv_mix(acc, xxh64(&wire1, 0x6382_5363));
    }

    // Strict length-check Wasm exception tests
    let mut caught = 0u64;
    let sample = build_dhcp_exchange(0, &mut rng);
    let mut wire = encode_dhcp_packet(&sample).unwrap();

    // 1) Bad DHCP magic cookie -> $exn_bad_cookie
    wire[236] ^= 0xFF;
    if matches!(decode_dhcp_packet(&wire), Err(DhcpError::BadCookie)) {
        caught += 1;
    }
    wire[236] ^= 0xFF;

    // 2) Option 53 with invalid length 2 -> $exn_bad_len
    let mut bad_53 = wire[..240].to_vec();
    bad_53.extend_from_slice(&[53, 2, 1, 2, 255]);
    if matches!(decode_dhcp_packet(&bad_53), Err(DhcpError::BadLength)) {
        caught += 1;
    }

    // 3) Option 52 with invalid overload value 4 -> $exn_bad_overload
    let mut bad_52 = wire[..240].to_vec();
    bad_52.extend_from_slice(&[52, 1, 4, 255]);
    if matches!(decode_dhcp_packet(&bad_52), Err(DhcpError::BadOverload)) {
        caught += 1;
    }

    // 4) Truncated TLV option -> $exn_tlv_trunc
    let mut trunc_opt = wire[..240].to_vec();
    trunc_opt.extend_from_slice(&[82, 20, 1, 2, 0xAA]);
    if matches!(decode_dhcp_packet(&trunc_opt), Err(DhcpError::Truncated)) {
        caught += 1;
    }

    if caught != 4 {
        return 0xDEAD9000 | caught;
    }

    let exn_dig = unsafe { dhcp_exn_fault_digest() } as u32 as u64;
    acc = fnv_mix(acc, exn_dig);
    fnv_mix(acc, caught)
}
