module lease_pool;

import dhcp_wire;

extern(C) @nogc nothrow:

enum uint POOL_SIZE = 240;
enum uint POOL_BASE_IP = 0xC0A8640Au; // 192.168.100.10
enum uint SERVER_IP = 0xC0A86401u;    // 192.168.100.1
enum uint SUBNET_MASK = 0xFFFFFF00u;
enum uint DNS1_IP = 0x01010101u;
enum uint DNS2_IP = 0x08080808u;

enum uint OFFER_TTL_TICKS = 4;
enum uint LEASE_TTL_TICKS = 24;
enum uint QUARANTINE_TTL_TICKS = 10;

enum LeaseState : ubyte {
    Free = 0,
    Offered = 1,
    Bound = 2,
    Declined = 3
}

struct LeaseEntry {
    LeaseState state;
    ulong client_key;
    uint expiry_tick;
    uint xid;
}

struct DhcpLeasePool {
    ulong[4] alloc_bmp;       // bit=1 if Offered or Bound
    ulong[4] quarantine_bmp;  // bit=1 if Declined (conflict)
    LeaseEntry[POOL_SIZE] entries;
    uint tick_now;
    uint offers_issued;
    uint acks_issued;
    uint naks_issued;
    uint releases;
    uint declines;
    uint expiries;
    ulong digest;
}

void lease_pool_init(DhcpLeasePool* p) {
    memset(p, 0, DhcpLeasePool.sizeof);
    p.digest = 0xcbf29ce484222325UL;
}

private void bmp_set(ulong* bmp, uint idx) {
    bmp[idx >> 6] |= (1UL << (idx & 63));
}

private void bmp_clear(ulong* bmp, uint idx) {
    bmp[idx >> 6] &= ~(1UL << (idx & 63));
}

private bool bmp_test(const(ulong)* bmp, uint idx) {
    return (bmp[idx >> 6] & (1UL << (idx & 63))) != 0;
}

private ulong compute_client_key(const(DhcpPacket)* pkt) {
    ulong k = 0xcbf29ce484222325UL;
    if (pkt.client_id_len > 0) {
        return fnv1a64_bytes(k, pkt.client_id.ptr, pkt.client_id_len);
    }
    return fnv1a64_bytes(k, pkt.chaddr.ptr, 6);
}

private int find_client_slot(const(DhcpLeasePool)* p, ulong ckey) {
    for (uint i = 0; i < POOL_SIZE; i++) {
        if (p.entries[i].state != LeaseState.Free && p.entries[i].state != LeaseState.Declined) {
            if (p.entries[i].client_key == ckey) return cast(int)i;
        }
    }
    return -1;
}

private int find_free_slot(const(DhcpLeasePool)* p) {
    for (uint w = 0; w < 4; w++) {
        ulong busy = p.alloc_bmp[w] | p.quarantine_bmp[w];
        ulong avail = ~busy;
        if (avail != 0) {
            for (uint b = 0; b < 64; b++) {
                uint idx = w * 64 + b;
                if (idx >= POOL_SIZE) break;
                if ((avail & (1UL << b)) != 0) return cast(int)idx;
            }
        }
    }
    return -1;
}

uint lease_pool_active_count(const(DhcpLeasePool)* p) {
    uint cnt = 0;
    for (uint i = 0; i < POOL_SIZE; i++) {
        if (bmp_test(p.alloc_bmp.ptr, i)) cnt++;
    }
    return cnt;
}

private void fill_common_reply(const(DhcpPacket)* req, DhcpPacket* resp, DhcpMsgType mtype, uint yiaddr) {
    memset(resp, 0, DhcpPacket.sizeof);
    resp.op = 2; // BOOTREPLY
    resp.htype = req.htype;
    resp.hlen = req.hlen;
    resp.xid = req.xid;
    resp.flags = req.flags;
    resp.ciaddr = (mtype == DhcpMsgType.Ack && req.ciaddr != 0) ? req.ciaddr : 0;
    resp.yiaddr = yiaddr;
    resp.siaddr = SERVER_IP;
    resp.giaddr = req.giaddr;
    memcpy(resp.chaddr.ptr, req.chaddr.ptr, 16);
    resp.msg_type = mtype;
    resp.server_id = SERVER_IP;
    resp.has_server_id = true;

    if (mtype == DhcpMsgType.Offer || mtype == DhcpMsgType.Ack) {
        resp.lease_time = LEASE_TTL_TICKS * 300u;
        resp.t1_time = resp.lease_time / 2u;
        resp.t2_time = (resp.lease_time * 7u) / 8u;
        // Include PRL-requested options
        for (ubyte i = 0; i < req.param_req_len; i++) {
            ubyte opt = req.param_req_list[i];
            if (opt == OPT_SUBNET_MASK) resp.subnet_mask = SUBNET_MASK;
            else if (opt == OPT_ROUTER) resp.router = SERVER_IP;
            else if (opt == OPT_DNS) {
                resp.dns_servers[0] = DNS1_IP;
                resp.dns_servers[1] = DNS2_IP;
                resp.dns_count = 2;
            }
        }
        if (resp.subnet_mask == 0) resp.subnet_mask = SUBNET_MASK;
    }
}

bool lease_pool_process(DhcpLeasePool* p, const(DhcpPacket)* req, DhcpPacket* resp) {
    ulong ckey = compute_client_key(req);
    p.digest = fnv1a64_u64(p.digest, ckey ^ req.xid);
    if (req.has_relay) p.digest = fnv1a64_u64(p.digest, req.relay_digest);

    if (req.msg_type == DhcpMsgType.Discover) {
        int slot = find_client_slot(p, ckey);
        if (slot < 0 && req.has_requested_ip &&
            req.requested_ip >= POOL_BASE_IP && req.requested_ip < POOL_BASE_IP + POOL_SIZE) {
            uint candidate = req.requested_ip - POOL_BASE_IP;
            if (!bmp_test(p.alloc_bmp.ptr, candidate) && !bmp_test(p.quarantine_bmp.ptr, candidate)) {
                slot = cast(int)candidate;
            }
        }
        if (slot < 0) slot = find_free_slot(p);
        if (slot < 0) return false;

        uint idx = cast(uint)slot;
        bmp_set(p.alloc_bmp.ptr, idx);
        p.entries[idx].state = LeaseState.Offered;
        p.entries[idx].client_key = ckey;
        p.entries[idx].expiry_tick = p.tick_now + OFFER_TTL_TICKS;
        p.entries[idx].xid = req.xid;
        p.offers_issued++;

        uint ip = POOL_BASE_IP + idx;
        fill_common_reply(req, resp, DhcpMsgType.Offer, ip);
        p.digest = fnv1a64_u64(p.digest, ip);
        return true;
    }

    if (req.msg_type == DhcpMsgType.Request) {
        uint target_ip = req.has_requested_ip ? req.requested_ip : req.ciaddr;
        if (req.has_server_id && req.server_id != SERVER_IP) {
            return false; // meant for another DHCP server
        }
        if (target_ip < POOL_BASE_IP || target_ip >= POOL_BASE_IP + POOL_SIZE) {
            p.naks_issued++;
            fill_common_reply(req, resp, DhcpMsgType.Nak, 0);
            p.digest = fnv1a64_u64(p.digest, 0xBAD00001UL);
            return true;
        }
        uint idx = target_ip - POOL_BASE_IP;
        if (bmp_test(p.quarantine_bmp.ptr, idx) ||
            (bmp_test(p.alloc_bmp.ptr, idx) && p.entries[idx].client_key != ckey)) {
            p.naks_issued++;
            fill_common_reply(req, resp, DhcpMsgType.Nak, 0);
            p.digest = fnv1a64_u64(p.digest, 0xBAD00002UL);
            return true;
        }

        bmp_set(p.alloc_bmp.ptr, idx);
        p.entries[idx].state = LeaseState.Bound;
        p.entries[idx].client_key = ckey;
        p.entries[idx].expiry_tick = p.tick_now + LEASE_TTL_TICKS;
        p.entries[idx].xid = req.xid;
        p.acks_issued++;

        fill_common_reply(req, resp, DhcpMsgType.Ack, target_ip);
        p.digest = fnv1a64_u64(p.digest, target_ip ^ (cast(ulong)p.acks_issued << 32));
        return true;
    }

    if (req.msg_type == DhcpMsgType.Release) {
        uint ip = req.ciaddr;
        if (ip >= POOL_BASE_IP && ip < POOL_BASE_IP + POOL_SIZE) {
            uint idx = ip - POOL_BASE_IP;
            if (p.entries[idx].state == LeaseState.Bound && p.entries[idx].client_key == ckey) {
                bmp_clear(p.alloc_bmp.ptr, idx);
                p.entries[idx].state = LeaseState.Free;
                p.entries[idx].client_key = 0;
                p.releases++;
                p.digest = fnv1a64_u64(p.digest, ip ^ 0x52454C53UL);
            }
        }
        return false;
    }

    if (req.msg_type == DhcpMsgType.Decline) {
        uint ip = req.has_requested_ip ? req.requested_ip : req.ciaddr;
        if (ip >= POOL_BASE_IP && ip < POOL_BASE_IP + POOL_SIZE) {
            uint idx = ip - POOL_BASE_IP;
            bmp_clear(p.alloc_bmp.ptr, idx);
            bmp_set(p.quarantine_bmp.ptr, idx);
            p.entries[idx].state = LeaseState.Declined;
            p.entries[idx].client_key = 0;
            p.entries[idx].expiry_tick = p.tick_now + QUARANTINE_TTL_TICKS;
            p.declines++;
            p.digest = fnv1a64_u64(p.digest, ip ^ 0x4445434CUL);
        }
        return false;
    }

    return false;
}

void lease_pool_tick(DhcpLeasePool* p) {
    p.tick_now++;
    for (uint i = 0; i < POOL_SIZE; i++) {
        LeaseState st = p.entries[i].state;
        if (st == LeaseState.Free) continue;
        if (p.tick_now >= p.entries[i].expiry_tick) {
            if (st == LeaseState.Offered || st == LeaseState.Bound) {
                bmp_clear(p.alloc_bmp.ptr, i);
                p.expiries++;
            } else if (st == LeaseState.Declined) {
                bmp_clear(p.quarantine_bmp.ptr, i);
            }
            p.entries[i].state = LeaseState.Free;
            p.entries[i].client_key = 0;
        }
    }
}
