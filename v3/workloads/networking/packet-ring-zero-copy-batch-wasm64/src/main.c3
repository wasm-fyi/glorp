module main;
import ring;
import filter_hooks;

char[ring::UMEM_FRAMES * ring::FRAME_SIZE] g_umem;
AddrRing g_fill_ring;
XdpRing g_rx_ring;
XdpRing g_tx_ring;
AddrRing g_comp_ring;

ulong[ring::BATCH_SIZE] g_addr_batch;
XdpDesc[ring::BATCH_SIZE] g_rx_batch;
XdpDesc[ring::BATCH_SIZE] g_tx_batch;
ulong[ring::BATCH_SIZE] g_comp_batch;

fn ulong xorshift64(ulong* s) @inline
{
    ulong x = *s;
    x ^= x << 13;
    x ^= x >> 7;
    x ^= x << 17;
    *s = x;
    return x;
}

fn ulong fnv64(ulong h, ulong v) @inline
{
    return (h ^ v) * 1099511628211;
}

fn uint synthesize_packet(char* dst, uint seq, ulong* rng)
{
    ulong r = xorshift64(rng);
    bool with_vlan = (seq & 3) == 1;
    uint l2_off = with_vlan ? 18 : 14;
    uint payload_len = 48 + (uint)(r & 255);
    uint total_len = l2_off + 20 + 20 + payload_len;

    // Dst MAC / Src MAC
    for (uint i = 0; i < 6; i++)
    {
        dst[i] = (char)((r >> (i * 4)) & 0xFF);
        dst[6 + i] = (char)(((r >> (i * 5)) & 0xFE)); // clear multicast bit on normal pkts
    }
    if ((seq % 37) == 0) dst[6] |= 0x01; // inject occasional invalid multicast src MAC

    if (with_vlan)
    {
        filter_hooks::write_be16(dst + 12, 0x8100);
        ushort vid = ((seq % 29) == 0) ? 666 : (ushort)(10 + (seq & 31));
        filter_hooks::write_be16(dst + 14, vid);
        filter_hooks::write_be16(dst + 16, 0x0800);
    }
    else
    {
        filter_hooks::write_be16(dst + 12, 0x0800);
    }

    char* ip = dst + l2_off;
    ip[0] = 0x45; // IPv4, IHL=5 (20 bytes)
    ip[1] = (char)((seq & 7) << 2);
    filter_hooks::write_be16(ip + 2, (ushort)(total_len - l2_off));
    filter_hooks::write_be16(ip + 4, (ushort)seq);
    filter_hooks::write_be16(ip + 6, 0x4000);
    ip[8] = ((seq % 41) == 0) ? 1 : 64; // TTL=1 edge case
    bool is_udp = (seq & 1) == 0;
    ip[9] = is_udp ? 17 : 6;
    ip[10] = 0;
    ip[11] = 0;

    // Src IP: 172.16.x.y
    ip[12] = 172;
    ip[13] = 16;
    ip[14] = (char)(r >> 8);
    ip[15] = (char)(r >> 16);

    // Dst IP: mix of 10.16.x.y (VIP), 192.168.1.y (local), 198.51.100.y (forward)
    if ((seq % 3) == 0)
    {
        ip[16] = 10; ip[17] = 16; ip[18] = (char)(seq & 15); ip[19] = (char)(r & 255);
    }
    else if ((seq % 3) == 1)
    {
        ip[16] = 192; ip[17] = 168; ip[18] = 1; ip[19] = (char)(r & 255);
    }
    else
    {
        ip[16] = 198; ip[17] = 51; ip[18] = 100; ip[19] = (char)(r & 255);
    }

    ushort csum = filter_hooks::ipv4_hdr_checksum(ip, 20);
    if ((seq % 53) == 0) csum ^= 0x00FF; // inject occasional bad IP checksum
    filter_hooks::write_be16(ip + 10, csum);

    // Transport L4 + payload
    char* l4 = ip + 20;
    ushort sport = (ushort)(1024 + (seq * 17) % 60000);
    ushort dport = is_udp ? ((seq & 2) == 0 ? (ushort)443 : (ushort)5353) : ((seq % 19) == 0 ? (ushort)23 : (ushort)443);
    filter_hooks::write_be16(l4, sport);
    filter_hooks::write_be16(l4 + 2, dport);
    for (uint i = 4; i < 20 + payload_len; i++)
    {
        l4[i] = (char)((r >> ((i & 7) * 8)) ^ seq ^ i);
    }
    if (!is_udp)
    {
        l4[13] = (seq % 7 == 0) ? (char)0x02 : (char)0x18; // SYN vs PSH|ACK
    }
    else
    {
        l4[8] = (char)(0x80 | (seq & 0x3F)); // QUIC long header bit
    }

    return total_len;
}

fn ulong benchmark() @export("benchmark")
{
    ring::addr_ring_init(&g_fill_ring);
    ring::xdp_ring_init(&g_rx_ring);
    ring::xdp_ring_init(&g_tx_ring);
    ring::addr_ring_init(&g_comp_ring);

    // Seed fill ring with initial 255 UMEM frame addresses in batches of 64
    ulong[ring::BATCH_SIZE] init_addrs;
    uint next_frame = 0;
    for (uint b = 0; b < 3; b++)
    {
        for (uint i = 0; i < ring::BATCH_SIZE; i++)
        {
            init_addrs[i] = (ulong)next_frame * ring::FRAME_SIZE;
            next_frame++;
        }
        ring::addr_ring_push_batch(&g_fill_ring, &init_addrs[0], ring::BATCH_SIZE);
    }
    for (uint i = 0; i < 63; i++)
    {
        init_addrs[i] = (ulong)next_frame * ring::FRAME_SIZE;
        next_frame++;
    }
    ring::addr_ring_push_batch(&g_fill_ring, &init_addrs[0], 63);

    ulong rng = 0x9E3779B97F4A7C15;
    ulong h = 14695981039346656037;
    uint seq = 1;
    ulong total_rx = 0;
    ulong total_tx = 0;
    ulong total_drop = 0;
    ulong total_local = 0;

    // Run 32 batch rounds (up to 64 packets/round = 2048 packets)
    for (uint round = 0; round < 32; round++)
    {
        // 1. NIC driver pops up to 64 free UMEM frames from fill_ring, fills packets, pushes to rx_ring
        uint popped = ring::addr_ring_pop_batch(&g_fill_ring, &g_addr_batch[0], ring::BATCH_SIZE);
        for (uint i = 0; i < popped; i++)
        {
            ulong addr = g_addr_batch[i];
            uint pkt_len = synthesize_packet(&g_umem[addr], seq, &rng);
            g_rx_batch[i] = { addr, pkt_len, seq & 7 };
            seq++;
        }
        uint rx_pushed = ring::xdp_ring_push_batch(&g_rx_ring, &g_rx_batch[0], popped);

        // 2. XDP batch consumer pops 64 descriptors from rx_ring and dispatches funcref hook chain
        uint rx_got = ring::xdp_ring_pop_batch(&g_rx_ring, &g_rx_batch[0], ring::BATCH_SIZE);
        total_rx += rx_got;

        uint tx_cnt = 0;
        uint comp_cnt = 0;
        for (uint i = 0; i < rx_got; i++)
        {
            XdpDesc* d = &g_rx_batch[i];
            // Pipeline of 3 funcref table hooks per descriptor (L2 -> L3 -> L4/QoS/Sample)
            uint h0_idx = 0;
            uint h1_idx = 1;
            uint h2_idx = 2 + ((i + round) & 3); // cycles across hooks 2..5

            HookResult r0 = filter_hooks::g_hook_table[h0_idx](d, &g_umem[0], (uint)(seq + i));
            HookResult r1 = (r0.action != FilterAction.DROP)
                ? filter_hooks::g_hook_table[h1_idx](d, &g_umem[0], r0.score)
                : r0;
            HookResult r2 = (r1.action != FilterAction.DROP)
                ? filter_hooks::g_hook_table[h2_idx](d, &g_umem[0], r1.score)
                : r1;

            h = fnv64(h, (ulong)r2.action);
            h = fnv64(h, (ulong)r2.score);
            h = fnv64(h, r2.tag);

            if (r2.action == FilterAction.DROP)
            {
                total_drop++;
                g_comp_batch[comp_cnt++] = d.addr;
            }
            else if (r2.action == FilterAction.PASS_LOCAL)
            {
                total_local++;
                g_comp_batch[comp_cnt++] = d.addr;
            }
            else
            {
                // TX_FORWARD or REDIRECT_VIP -> enqueue zero-copy descriptor onto TX ring
                g_tx_batch[tx_cnt++] = { d.addr, d.len, (uint)r2.action };
            }
        }

        // 3. Push forwarded descriptors to tx_ring, drain tx_ring to comp_ring
        ring::xdp_ring_push_batch(&g_tx_ring, &g_tx_batch[0], tx_cnt);
        uint tx_drained = ring::xdp_ring_pop_batch(&g_tx_ring, &g_tx_batch[0], ring::BATCH_SIZE);
        total_tx += tx_drained;
        for (uint i = 0; i < tx_drained; i++)
        {
            g_comp_batch[comp_cnt++] = g_tx_batch[i].addr;
        }

        // 4. Bulk-copy completed UMEM frame addresses through comp_ring back to fill_ring
        ring::addr_ring_push_batch(&g_comp_ring, &g_comp_batch[0], comp_cnt);
        uint reclaimed = ring::addr_ring_pop_batch(&g_comp_ring, &g_addr_batch[0], ring::BATCH_SIZE);
        ring::addr_ring_push_batch(&g_fill_ring, &g_addr_batch[0], reclaimed);

        h = fnv64(h, ((ulong)rx_pushed << 32) | (ulong)reclaimed);
    }

    h = fnv64(h, total_rx);
    h = fnv64(h, total_tx);
    h = fnv64(h, total_drop);
    h = fnv64(h, total_local);
    h = fnv64(h, ((ulong)g_fill_ring.producer << 32) | (ulong)g_fill_ring.consumer);
    return h;
}
