module main;

import dhcp_wire;
import lease_pool;

extern(C) @nogc nothrow:

private __gshared DhcpLeasePool g_pool;
private __gshared ubyte[600] g_wire_req;
private __gshared ubyte[600] g_wire_resp;

private void build_overloaded_discover(ubyte* wire, uint xid, const(ubyte)* mac) {
    memset(wire, 0, 300);
    wire[0] = 1; // BOOTREQUEST
    wire[1] = 1; // Ethernet
    wire[2] = 6;
    write_u32_be(wire + 4, xid);
    write_u16_be(wire + 10, 0x8000); // broadcast
    wire[24] = 192; wire[25] = 168; wire[26] = 100; wire[27] = 254; // giaddr relay
    memcpy(wire + 28, mac, 6);

    // Put Option 53 (DISCOVER) + Option 55 (PRL) + Option 82 (Relay Agent) in sname[64] (offset 44)
    size_t sp = 44;
    wire[sp++] = OPT_MSG_TYPE; wire[sp++] = 1; wire[sp++] = cast(ubyte)DhcpMsgType.Discover;
    wire[sp++] = OPT_PARAM_REQ_LIST; wire[sp++] = 3;
    wire[sp++] = OPT_SUBNET_MASK; wire[sp++] = OPT_ROUTER; wire[sp++] = OPT_DNS;
    wire[sp++] = OPT_RELAY_AGENT; wire[sp++] = 10;
    wire[sp++] = 1; wire[sp++] = 3; wire[sp++] = 'e'; wire[sp++] = 't'; wire[sp++] = 'h'; // Circuit-ID
    wire[sp++] = 2; wire[sp++] = 3; wire[sp++] = 's'; wire[sp++] = 'w'; wire[sp++] = '1'; // Remote-ID
    wire[sp++] = OPT_END;

    // Put Option 61 (Client-ID) + Option 12 (Hostname) in file[128] (offset 108)
    size_t fp = 108;
    wire[fp++] = OPT_CLIENT_ID; wire[fp++] = 7; wire[fp++] = 1;
    memcpy(wire + fp, mac, 6); fp += 6;
    wire[fp++] = OPT_HOSTNAME; wire[fp++] = 6;
    wire[fp++] = 'n'; wire[fp++] = 'o'; wire[fp++] = 'd'; wire[fp++] = 'e'; wire[fp++] = '0'; wire[fp++] = '1';
    wire[fp++] = OPT_END;

    // Magic cookie + Option 52 (overload = 3 -> both file and sname)
    write_u32_be(wire + BOOTP_HEADER_LEN, DHCP_MAGIC_COOKIE);
    size_t op = DHCP_MIN_LEN;
    wire[op++] = OPT_OVERLOAD; wire[op++] = 1; wire[op++] = 3;
    wire[op++] = OPT_END;
}

private void synth_mac(uint cid, ubyte* mac) {
    mac[0] = 0x52;
    mac[1] = 0x54;
    mac[2] = 0x00;
    mac[3] = cast(ubyte)((cid >> 8) & 0xFF);
    mac[4] = cast(ubyte)(cid & 0xFF);
    mac[5] = cast(ubyte)(0x10 + (cid * 7));
}

ulong benchmark() {
    lease_pool_init(&g_pool);

    // 1. Verify Option-52 overloaded BOOTP packet parsing + DORA round-trip
    {
        ubyte[6] mac0 = [0x52, 0x54, 0x00, 0xAB, 0xCD, 0x01];
        build_overloaded_discover(g_wire_req.ptr, 0xCAFE1001u, mac0.ptr);
        DhcpPacket dp, rp;
        if (!dhcp_decode(g_wire_req.ptr, 300, &dp)) return 0xDEAD000700000001UL;
        if (dp.msg_type != DhcpMsgType.Discover || !dp.has_relay || dp.client_id_len != 7 || dp.hostname_len != 6) {
            return 0xDEAD000700000002UL;
        }
        if (!lease_pool_process(&g_pool, &dp, &rp)) return 0xDEAD000700000003UL;
        size_t rlen = dhcp_encode(&rp, g_wire_resp.ptr, g_wire_resp.length);
        if (rlen == 0) return 0xDEAD000700000004UL;
        DhcpPacket rp2;
        if (!dhcp_decode(g_wire_resp.ptr, rlen, &rp2) || rp2.msg_type != DhcpMsgType.Offer || rp2.yiaddr != POOL_BASE_IP) {
            return 0xDEAD000700000005UL;
        }
    }

    // 2. Simulate 80 ticks across 140 clients: DORA handshakes, renewals, releases, declines, NAKs, expiry
    for (uint tick = 0; tick < 80; tick++) {
        for (uint step = 0; step < 6; step++) {
            uint cid = (tick * 6 + step) % 140;
            ubyte[6] mac;
            synth_mac(cid, mac.ptr);

            DhcpPacket req, resp, dec_resp;
            memset(&req, 0, DhcpPacket.sizeof);
            req.op = 1; req.htype = 1; req.hlen = 6;
            req.xid = 0x10000000u + tick * 16 + step;
            memcpy(req.chaddr.ptr, mac.ptr, 6);
            req.client_id_len = 7;
            req.client_id[0] = 1;
            memcpy(req.client_id.ptr + 1, mac.ptr, 6);
            req.param_req_len = 3;
            req.param_req_list[0] = OPT_SUBNET_MASK;
            req.param_req_list[1] = OPT_ROUTER;
            req.param_req_list[2] = OPT_DNS;
            req.msg_type = DhcpMsgType.Discover;

            size_t wlen = dhcp_encode(&req, g_wire_req.ptr, g_wire_req.length);
            DhcpPacket parsed;
            if (!dhcp_decode(g_wire_req.ptr, wlen, &parsed)) return 0xDEAD000700000006UL;

            if (lease_pool_process(&g_pool, &parsed, &resp)) {
                size_t olen = dhcp_encode(&resp, g_wire_resp.ptr, g_wire_resp.length);
                if (!dhcp_decode(g_wire_resp.ptr, olen, &dec_resp)) return 0xDEAD000700000007UL;

                // Send DHCPREQUEST for the offered IP
                uint offered_ip = dec_resp.yiaddr;
                req.msg_type = DhcpMsgType.Request;
                req.has_requested_ip = true;
                req.requested_ip = offered_ip;
                req.has_server_id = true;
                req.server_id = SERVER_IP;
                wlen = dhcp_encode(&req, g_wire_req.ptr, g_wire_req.length);
                if (!dhcp_decode(g_wire_req.ptr, wlen, &parsed)) return 0xDEAD000700000008UL;

                if (lease_pool_process(&g_pool, &parsed, &resp)) {
                    olen = dhcp_encode(&resp, g_wire_resp.ptr, g_wire_resp.length);
                    if (!dhcp_decode(g_wire_resp.ptr, olen, &dec_resp)) return 0xDEAD000700000009UL;
                    g_pool.digest = fnv1a64_bytes(g_pool.digest, g_wire_resp.ptr, olen);

                    // Occasional ARP-conflict DECLINE or explicit RELEASE
                    if ((cid % 19) == 0 && (tick & 3) == 1) {
                        req.msg_type = DhcpMsgType.Decline;
                        wlen = dhcp_encode(&req, g_wire_req.ptr, g_wire_req.length);
                        if (dhcp_decode(g_wire_req.ptr, wlen, &parsed)) {
                            lease_pool_process(&g_pool, &parsed, &resp);
                        }
                    } else if ((cid % 11) == 0 && (tick & 3) == 2) {
                        req.msg_type = DhcpMsgType.Release;
                        req.has_requested_ip = false;
                        req.ciaddr = offered_ip;
                        wlen = dhcp_encode(&req, g_wire_req.ptr, g_wire_req.length);
                        if (dhcp_decode(g_wire_req.ptr, wlen, &parsed)) {
                            lease_pool_process(&g_pool, &parsed, &resp);
                        }
                    }
                }
            }
        }

        // Occasional out-of-subnet REQUEST to exercise DHCPNAK
        if ((tick % 10) == 0) {
            DhcpPacket bad, resp;
            memset(&bad, 0, DhcpPacket.sizeof);
            bad.op = 1; bad.htype = 1; bad.hlen = 6;
            bad.xid = 0xBAD00000u + tick;
            bad.msg_type = DhcpMsgType.Request;
            bad.has_requested_ip = true;
            bad.requested_ip = 0x0A000055u; // 10.0.0.85 (wrong subnet)
            bad.has_server_id = true;
            bad.server_id = SERVER_IP;
            lease_pool_process(&g_pool, &bad, &resp);
        }

        lease_pool_tick(&g_pool);
    }

    if (g_pool.offers_issued == 0 || g_pool.acks_issued == 0 || g_pool.naks_issued == 0 ||
        g_pool.declines == 0 || g_pool.releases == 0 || g_pool.expiries == 0) {
        return 0xDEAD00070000000AUL;
    }

    ulong h = g_pool.digest;
    h = fnv1a64_u64(h, g_pool.offers_issued);
    h = fnv1a64_u64(h, g_pool.acks_issued);
    h = fnv1a64_u64(h, g_pool.naks_issued);
    h = fnv1a64_u64(h, g_pool.releases);
    h = fnv1a64_u64(h, g_pool.declines);
    h = fnv1a64_u64(h, g_pool.expiries);
    h = fnv1a64_u64(h, lease_pool_active_count(&g_pool));
    return h;
}
