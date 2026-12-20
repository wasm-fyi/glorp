use alloc::vec::Vec;
use xxhash_rust::xxh64::xxh64;
use crate::channel::{decode_channel_data, encode_channel_data, is_channel_data};
use crate::relay::{FiveTuple, RelayAction, TurnServer};
use crate::stun::{
    compute_long_term_key, SocketAddr, StunAttr, StunMessage, MSG_ALLOCATE_ERR, MSG_ALLOCATE_OK,
    MSG_ALLOCATE_REQ, MSG_CHANNEL_BIND_ERR, MSG_CHANNEL_BIND_OK, MSG_CHANNEL_BIND_REQ,
    MSG_CREATE_PERM_OK, MSG_CREATE_PERM_REQ, MSG_DATA_IND, MSG_REFRESH_OK, MSG_REFRESH_REQ,
    MSG_SEND_IND, PROTO_UDP,
};

fn next_txn(seed: &mut u64) -> [u8; 12] {
    let mut out = [0u8; 12];
    for chunk in out.chunks_mut(4) {
        let mut x = *seed;
        x ^= x >> 12;
        x ^= x << 25;
        x ^= x >> 27;
        *seed = x;
        let v = x.wrapping_mul(0x2545F4914F6CDD1D);
        chunk.copy_from_slice(&(v as u32).to_le_bytes());
    }
    out
}

fn make_payload(seed: u64, len: usize) -> Vec<u8> {
    let mut out = Vec::with_capacity(len);
    let mut s = seed ^ 0x9E37_79B9_7F4A_7C15;
    for i in 0..len {
        s = s.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407 ^ (i as u64));
        out.push((s >> 24) as u8);
    }
    out
}

pub fn run_turn_simulation() -> u64 {
    let realm = b"turn.glorp.net";
    let mut srv = TurnServer::new(realm, [198, 51, 100, 10], [0x20, 0x01, 0x0d, 0xb8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 10]);

    let users: [(&[u8], &[u8]); 4] = [
        (b"alice", b"alpha-secret-1"),
        (b"bob", b"bravo-secret-2"),
        (b"carol", b"charlie-secret-3"),
        (b"dave", b"delta-secret-4"),
    ];
    for (u, p) in users {
        srv.add_user(u, p);
    }

    let server_v4 = SocketAddr::v4(198, 51, 100, 10, 3478);
    let server_v6 = SocketAddr::v6([0x20, 0x01, 0x0d, 0xb8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 10], 3478);

    let clients: [(FiveTuple, &[u8], &[u8], bool); 6] = [
        (
            FiveTuple {
                client: SocketAddr::v4(192, 0, 2, 11, 51001),
                server: server_v4,
                proto: PROTO_UDP,
            },
            b"alice",
            b"alpha-secret-1",
            true, // request EVEN-PORT + RTCP reservation
        ),
        (
            FiveTuple {
                client: SocketAddr::v4(192, 0, 2, 12, 51002),
                server: server_v4,
                proto: PROTO_UDP,
            },
            b"bob",
            b"bravo-secret-2",
            false,
        ),
        (
            FiveTuple {
                client: SocketAddr::v4(192, 0, 2, 13, 51003),
                server: server_v4,
                proto: PROTO_UDP,
            },
            b"carol",
            b"charlie-secret-3",
            false,
        ),
        (
            FiveTuple {
                client: SocketAddr::v4(192, 0, 2, 14, 51004),
                server: server_v4,
                proto: PROTO_UDP,
            },
            b"dave",
            b"delta-secret-4",
            true,
        ),
        (
            FiveTuple {
                client: SocketAddr::v6([0x20, 0x01, 0x0d, 0xb8, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0x21], 52001),
                server: server_v6,
                proto: PROTO_UDP,
            },
            b"alice",
            b"alpha-secret-1",
            false,
        ),
        (
            FiveTuple {
                client: SocketAddr::v6([0x20, 0x01, 0x0d, 0xb8, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 0x22], 52002),
                server: server_v6,
                proto: PROTO_UDP,
            },
            b"bob",
            b"bravo-secret-2",
            false,
        ),
    ];

    let mut digest_stream: Vec<u8> = Vec::with_capacity(8192);
    let mut seed: u64 = 0x1234_5678_9ABC_DEF0;
    let mut now_ms: u64 = 1_000_000;

    let mut relay_addrs: [Option<SocketAddr>; 6] = [None; 6];
    let mut rtcp_tokens: Vec<(usize, [u8; 8])> = Vec::new();
    let mut nonces: Vec<Vec<u8>> = Vec::with_capacity(6);

    // Phase 1: Unauthenticated Allocate -> 401 challenge -> Authenticated Allocate
    for (idx, (tuple, user, pass, even_port)) in clients.iter().enumerate() {
        let mut req1 = StunMessage::new(MSG_ALLOCATE_REQ, next_txn(&mut seed));
        req1.attrs.push(StunAttr::RequestedTransport(PROTO_UDP));
        let wire1 = req1.encode(None, true);
        let acts1 = srv.handle_client_packet(now_ms, *tuple, &wire1);
        assert_eq!(acts1.len(), 1);
        let challenge_pkt = match &acts1[0] {
            RelayAction::ToClient(_, p) => p,
            _ => panic!(),
        };
        let chal = StunMessage::decode(challenge_pkt, None).unwrap();
        assert_eq!(chal.msg_type, MSG_ALLOCATE_ERR);
        assert_eq!(chal.error_code(), Some(401));
        let nonce = chal.nonce().unwrap().to_vec();
        let chal_realm = chal.realm().unwrap().to_vec();
        nonces.push(nonce.clone());

        let key = compute_long_term_key(user, &chal_realm, pass);
        let mut req2 = StunMessage::new(MSG_ALLOCATE_REQ, next_txn(&mut seed));
        req2.attrs.push(StunAttr::Username(user.to_vec()));
        req2.attrs.push(StunAttr::Realm(chal_realm));
        req2.attrs.push(StunAttr::Nonce(nonce));
        req2.attrs.push(StunAttr::RequestedTransport(PROTO_UDP));
        req2.attrs.push(StunAttr::Lifetime(600));
        if *even_port {
            req2.attrs.push(StunAttr::EvenPort(true));
        }
        let wire2 = req2.encode(Some(&key), true);
        let acts2 = srv.handle_client_packet(now_ms, *tuple, &wire2);
        assert_eq!(acts2.len(), 1);
        let ok_pkt = match &acts2[0] {
            RelayAction::ToClient(_, p) => p,
            _ => panic!(),
        };
        let ok_msg = StunMessage::decode(ok_pkt, Some(&key)).unwrap();
        assert_eq!(ok_msg.msg_type, MSG_ALLOCATE_OK);
        assert_eq!(ok_msg.integrity_valid, Some(true));
        assert_eq!(ok_msg.fingerprint_valid, Some(true));
        relay_addrs[idx] = ok_msg.xor_relayed_addr();
        if let Some(tok) = ok_msg.reservation_token() {
            rtcp_tokens.push((idx, tok));
        }
        digest_stream.extend_from_slice(ok_pkt);
    }

    // Claim RTCP odd-port reservation for client 0 on an adjacent client port
    let rtcp_tuple = FiveTuple {
        client: SocketAddr::v4(192, 0, 2, 11, 51011),
        server: server_v4,
        proto: PROTO_UDP,
    };
    {
        let key0 = compute_long_term_key(b"alice", realm, b"alpha-secret-1");
        let mut rtcp_req = StunMessage::new(MSG_ALLOCATE_REQ, next_txn(&mut seed));
        rtcp_req.attrs.push(StunAttr::Username(b"alice".to_vec()));
        rtcp_req.attrs.push(StunAttr::Realm(realm.to_vec()));
        rtcp_req.attrs.push(StunAttr::Nonce(nonces[0].clone()));
        rtcp_req.attrs.push(StunAttr::RequestedTransport(PROTO_UDP));
        rtcp_req.attrs.push(StunAttr::ReservationToken(rtcp_tokens[0].1));
        let acts = srv.handle_client_packet(now_ms, rtcp_tuple, &rtcp_req.encode(Some(&key0), true));
        if let RelayAction::ToClient(_, p) = &acts[0] {
            let msg = StunMessage::decode(p, Some(&key0)).unwrap();
            assert_eq!(msg.msg_type, MSG_ALLOCATE_OK);
            let rtp_port = relay_addrs[0].unwrap().port;
            let rtcp_port = msg.xor_relayed_addr().unwrap().port;
            assert_eq!(rtcp_port, rtp_port + 1);
            digest_stream.extend_from_slice(p);
        } else {
            panic!();
        }
    }

    // Phase 2: CreatePermission and Send/Data Indication traffic (pre-ChannelBind)
    now_ms += 5_000;
    let peers_v4 = [
        SocketAddr::v4(203, 0, 113, 50, 40000),
        SocketAddr::v4(203, 0, 113, 51, 40001),
        SocketAddr::v4(203, 0, 113, 52, 40002),
    ];
    let peers_v6 = [
        SocketAddr::v6([0x20, 0x01, 0x0d, 0xb8, 0, 0, 9, 0, 0, 0, 0, 0, 0, 0, 0, 0x50], 41000),
        SocketAddr::v6([0x20, 0x01, 0x0d, 0xb8, 0, 0, 9, 0, 0, 0, 0, 0, 0, 0, 0, 0x51], 41001),
    ];

    for idx in 0..6 {
        let (tuple, user, pass, _) = clients[idx];
        let key = compute_long_term_key(user, realm, pass);
        let mut perm = StunMessage::new(MSG_CREATE_PERM_REQ, next_txn(&mut seed));
        perm.attrs.push(StunAttr::Username(user.to_vec()));
        perm.attrs.push(StunAttr::Realm(realm.to_vec()));
        perm.attrs.push(StunAttr::Nonce(nonces[idx].clone()));
        if idx < 4 {
            for p in peers_v4 {
                perm.attrs.push(StunAttr::XorPeerAddr(p));
            }
        } else {
            for p in peers_v6 {
                perm.attrs.push(StunAttr::XorPeerAddr(p));
            }
        }
        let acts = srv.handle_client_packet(now_ms, tuple, &perm.encode(Some(&key), true));
        if let RelayAction::ToClient(_, p) = &acts[0] {
            let m = StunMessage::decode(p, Some(&key)).unwrap();
            assert_eq!(m.msg_type, MSG_CREATE_PERM_OK);
            digest_stream.extend_from_slice(p);
        }

        // Send indication client -> peer
        let target_peer = if idx < 4 { peers_v4[0] } else { peers_v6[0] };
        let body = make_payload(seed + idx as u64, 96 + idx * 17);
        let mut send_ind = StunMessage::new(MSG_SEND_IND, next_txn(&mut seed));
        send_ind.attrs.push(StunAttr::XorPeerAddr(target_peer));
        send_ind.attrs.push(StunAttr::Data(body.clone()));
        let s_acts = srv.handle_client_packet(now_ms, tuple, &send_ind.encode(None, true));
        if let RelayAction::ToPeer { payload, .. } = &s_acts[0] {
            assert_eq!(payload.as_slice(), body.as_slice());
            digest_stream.extend_from_slice(payload);
        }

        // Peer inbound -> Data indication to client
        let peer_pkt = make_payload(seed + 100 + idx as u64, 110 + idx * 13);
        let relay = relay_addrs[idx].unwrap();
        if let Some(RelayAction::ToClient(_, d_wire)) =
            srv.handle_peer_datagram(now_ms, relay, target_peer, &peer_pkt)
        {
            let d_msg = StunMessage::decode(&d_wire, None).unwrap();
            assert_eq!(d_msg.msg_type, MSG_DATA_IND);
            assert_eq!(d_msg.data().unwrap(), peer_pkt.as_slice());
            digest_stream.extend_from_slice(&d_wire);
        } else {
            panic!();
        }
    }

    // Spoofed unauthorized peer must be dropped!
    let evil_peer = SocketAddr::v4(203, 0, 113, 250, 9999);
    assert!(srv
        .handle_peer_datagram(now_ms, relay_addrs[0].unwrap(), evil_peer, b"drop-me")
        .is_none());

    // Phase 3: ChannelBind (0x4000-0x7FFF) + conflict error + ChannelData bursts
    now_ms += 10_000;
    for idx in 0..6 {
        let (tuple, user, pass, _) = clients[idx];
        let key = compute_long_term_key(user, realm, pass);
        let target_peer = if idx < 4 { peers_v4[0] } else { peers_v6[0] };
        let ch = 0x4000u16 + (idx as u16) * 3;

        let mut bind = StunMessage::new(MSG_CHANNEL_BIND_REQ, next_txn(&mut seed));
        bind.attrs.push(StunAttr::Username(user.to_vec()));
        bind.attrs.push(StunAttr::Realm(realm.to_vec()));
        bind.attrs.push(StunAttr::Nonce(nonces[idx].clone()));
        bind.attrs.push(StunAttr::ChannelNumber(ch));
        bind.attrs.push(StunAttr::XorPeerAddr(target_peer));
        let acts = srv.handle_client_packet(now_ms, tuple, &bind.encode(Some(&key), true));
        if let RelayAction::ToClient(_, p) = &acts[0] {
            let m = StunMessage::decode(p, Some(&key)).unwrap();
            assert_eq!(m.msg_type, MSG_CHANNEL_BIND_OK);
        }

        // Test RFC 8656 conflict: same channel bound to different peer -> 400
        let conflict_peer = if idx < 4 { peers_v4[1] } else { peers_v6[1] };
        let mut bad_bind = StunMessage::new(MSG_CHANNEL_BIND_REQ, next_txn(&mut seed));
        bad_bind.attrs.push(StunAttr::Username(user.to_vec()));
        bad_bind.attrs.push(StunAttr::Realm(realm.to_vec()));
        bad_bind.attrs.push(StunAttr::Nonce(nonces[idx].clone()));
        bad_bind.attrs.push(StunAttr::ChannelNumber(ch));
        bad_bind.attrs.push(StunAttr::XorPeerAddr(conflict_peer));
        let bad_acts = srv.handle_client_packet(now_ms, tuple, &bad_bind.encode(Some(&key), true));
        if let RelayAction::ToClient(_, p) = &bad_acts[0] {
            let m = StunMessage::decode(p, Some(&key)).unwrap();
            assert_eq!(m.msg_type, MSG_CHANNEL_BIND_ERR);
            assert_eq!(m.error_code(), Some(400));
        }

        // Bidirectional ChannelData burst (16 rounds per client)
        for round in 0..16u64 {
            let tx_payload = make_payload(seed + round * 31 + idx as u64, 64 + ((round as usize) * 19) % 180);
            let cd_wire = encode_channel_data(ch, &tx_payload, (round & 1) == 1);
            assert!(is_channel_data(&cd_wire));
            let relay_acts = srv.handle_client_packet(now_ms, tuple, &cd_wire);
            assert_eq!(relay_acts.len(), 1);
            if let RelayAction::ToPeer { payload, .. } = &relay_acts[0] {
                assert_eq!(payload.as_slice(), tx_payload.as_slice());
            }

            let rx_payload = make_payload(seed + 5000 + round * 17 + idx as u64, 48 + ((round as usize) * 23) % 160);
            let back = srv
                .handle_peer_datagram(now_ms, relay_addrs[idx].unwrap(), target_peer, &rx_payload)
                .unwrap();
            if let RelayAction::ToClient(_, frame_wire) = back {
                let parsed = decode_channel_data(&frame_wire).unwrap();
                assert_eq!(parsed.channel, ch);
                assert_eq!(parsed.payload, rx_payload.as_slice());
                digest_stream.extend_from_slice(&frame_wire);
            }
        }
    }

    // Phase 4: Nonce rotation -> 438 Stale Nonce -> Refresh & Lifetime=0 delete + GC expiry
    now_ms += 100_000;
    srv.rotate_nonce(now_ms, b"nonce-epoch-0002");
    now_ms += 70_000; // prev_nonce grace window (60s) now expired

    // Client 0 attempts Refresh with old nonce -> 438 Stale Nonce, then retries with new nonce
    {
        let (tuple0, user0, pass0, _) = clients[0];
        let key0 = compute_long_term_key(user0, realm, pass0);
        let mut stale_ref = StunMessage::new(MSG_REFRESH_REQ, next_txn(&mut seed));
        stale_ref.attrs.push(StunAttr::Username(user0.to_vec()));
        stale_ref.attrs.push(StunAttr::Realm(realm.to_vec()));
        stale_ref.attrs.push(StunAttr::Nonce(nonces[0].clone()));
        stale_ref.attrs.push(StunAttr::Lifetime(1200));
        let acts = srv.handle_client_packet(now_ms, tuple0, &stale_ref.encode(Some(&key0), true));
        if let RelayAction::ToClient(_, p) = &acts[0] {
            let m = StunMessage::decode(p, None).unwrap();
            assert_eq!(m.error_code(), Some(438));
            let fresh_nonce = m.nonce().unwrap().to_vec();

            let mut good_ref = StunMessage::new(MSG_REFRESH_REQ, next_txn(&mut seed));
            good_ref.attrs.push(StunAttr::Username(user0.to_vec()));
            good_ref.attrs.push(StunAttr::Realm(realm.to_vec()));
            good_ref.attrs.push(StunAttr::Nonce(fresh_nonce));
            good_ref.attrs.push(StunAttr::Lifetime(1200));
            let acts2 = srv.handle_client_packet(now_ms, tuple0, &good_ref.encode(Some(&key0), true));
            if let RelayAction::ToClient(_, p2) = &acts2[0] {
                let m2 = StunMessage::decode(p2, Some(&key0)).unwrap();
                assert_eq!(m2.msg_type, MSG_REFRESH_OK);
                assert_eq!(m2.lifetime(), Some(1200));
                digest_stream.extend_from_slice(p2);
            }
        }
    }

    // Client 2 deletes allocation via Refresh(Lifetime = 0)
    {
        let (tuple2, user2, pass2, _) = clients[2];
        let key2 = compute_long_term_key(user2, realm, pass2);
        let mut del_ref = StunMessage::new(MSG_REFRESH_REQ, next_txn(&mut seed));
        del_ref.attrs.push(StunAttr::Username(user2.to_vec()));
        del_ref.attrs.push(StunAttr::Realm(realm.to_vec()));
        del_ref.attrs.push(StunAttr::Nonce(b"nonce-epoch-0002".to_vec()));
        del_ref.attrs.push(StunAttr::Lifetime(0));
        let acts = srv.handle_client_packet(now_ms, tuple2, &del_ref.encode(Some(&key2), true));
        if let RelayAction::ToClient(_, p) = &acts[0] {
            let m = StunMessage::decode(p, Some(&key2)).unwrap();
            assert_eq!(m.msg_type, MSG_REFRESH_OK);
            assert_eq!(m.lifetime(), Some(0));
        }
    }

    // Advance time past permission TTL (300s) and initial allocation TTL (600s)
    now_ms += 450_000;
    srv.gc_expired(now_ms);
    // Client 0 (refreshed to 1200s) remains alive, while unrefreshed allocations expired
    assert_eq!(srv.allocations.len(), 1);

    let telemetry = [
        srv.stats.allocations_created,
        srv.stats.allocations_refreshed,
        srv.stats.allocations_deleted,
        srv.stats.allocations_expired,
        srv.stats.auth_challenges,
        srv.stats.stale_nonces,
        srv.stats.permissions_installed,
        srv.stats.channels_bound,
        srv.stats.send_indications,
        srv.stats.data_indications,
        srv.stats.channel_data_rx,
        srv.stats.channel_data_tx,
        srv.stats.permission_drops,
        srv.stats.integrity_verified,
        srv.stats.fingerprint_verified,
    ];
    for t in telemetry {
        digest_stream.extend_from_slice(&t.to_le_bytes());
    }

    xxh64(&digest_stream, 0x7052_4E38_3635_3601)
}
