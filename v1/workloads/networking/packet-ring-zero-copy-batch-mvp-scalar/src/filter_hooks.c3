module filter_hooks;
import ring;

enum FilterAction : uint
{
    DROP,
    PASS_LOCAL,
    TX_FORWARD,
    REDIRECT_VIP
}

struct HookResult
{
    FilterAction action;
    uint score;
    ulong tag;
}

alias PacketHookFn = fn HookResult(XdpDesc* desc, char* umem_base, uint seed);

fn ushort read_be16(char* p) @inline
{
    return ((ushort)p[0] << 8) | (ushort)p[1];
}

fn uint read_be32(char* p) @inline
{
    return ((uint)p[0] << 24) | ((uint)p[1] << 16) | ((uint)p[2] << 8) | (uint)p[3];
}

fn void write_be16(char* p, ushort v) @inline
{
    p[0] = (char)(v >> 8);
    p[1] = (char)(v & 0xFF);
}

fn ushort ipv4_hdr_checksum(char* ip, uint ihl_bytes)
{
    uint sum = 0;
    for (uint i = 0; i < ihl_bytes; i += 2)
    {
        if (i == 10) continue; // skip checksum field
        sum += (uint)read_be16(ip + i);
    }
    while ((sum >> 16) != 0)
    {
        sum = (sum & 0xFFFF) + (sum >> 16);
    }
    return (ushort)(~sum & 0xFFFF);
}

fn HookResult hook_l2_vlan_acl(XdpDesc* desc, char* umem_base, uint seed)
{
    if (desc.len < 34) return { FilterAction.DROP, 1, 0xBAD1 };
    char* pkt = umem_base + desc.addr;
    ushort ethertype = read_be16(pkt + 12);
    // Reject multicast/broadcast source MAC (bit 0 of byte 6)
    if ((pkt[6] & 0x01) != 0) return { FilterAction.DROP, 2, 0xBAD2 };
    if (ethertype == 0x8100)
    {
        ushort vid = read_be16(pkt + 14) & 0x0FFF;
        if (vid == 666) return { FilterAction.DROP, 3, (ulong)vid };
        return { FilterAction.TX_FORWARD, (uint)vid + 10, (ulong)ethertype };
    }
    if (ethertype == 0x0800)
    {
        return { FilterAction.PASS_LOCAL, 20 + (seed & 7), 0x0800 };
    }
    return { FilterAction.DROP, 4, (ulong)ethertype };
}

fn HookResult hook_ipv4_checksum_lpm(XdpDesc* desc, char* umem_base, uint seed)
{
    if (desc.len < 34) return { FilterAction.DROP, 10, 0xBAD3 };
    char* pkt = umem_base + desc.addr;
    uint l2_off = (read_be16(pkt + 12) == 0x8100) ? 18 : 14;
    if (desc.len < l2_off + 20) return { FilterAction.DROP, 11, 0xBAD4 };

    char* ip = pkt + l2_off;
    uint ver = ((uint)ip[0] >> 4) & 0xF;
    uint ihl = ((uint)ip[0] & 0xF) * 4;
    if (ver != 4 || ihl < 20 || desc.len < l2_off + ihl)
    {
        return { FilterAction.DROP, 12, 0xBAD5 };
    }

    ushort expected = ipv4_hdr_checksum(ip, ihl);
    ushort got = read_be16(ip + 10);
    if (expected != got) return { FilterAction.DROP, 13, (ulong)expected };

    uint ttl = (uint)ip[8];
    if (ttl <= 1) return { FilterAction.DROP, 14, (ulong)ttl };

    uint dst_ip = read_be32(ip + 16);
    // Decrement TTL and update IPv4 header checksum incrementally in zero-copy UMEM
    ip[8] = (char)(ttl - 1);
    ushort new_csum = ipv4_hdr_checksum(ip, ihl);
    write_be16(ip + 10, new_csum);

    // Longest-prefix match simulation on /16 and /24 blocks
    if ((dst_ip & 0xFFFF0000) == 0x0A100000) // 10.16.0.0/16 -> VIP load balance
    {
        return { FilterAction.REDIRECT_VIP, (uint)new_csum ^ seed, (ulong)dst_ip };
    }
    if ((dst_ip & 0xFFFFFF00) == 0xC0A80100) // 192.168.1.0/24 -> local stack
    {
        return { FilterAction.PASS_LOCAL, (uint)new_csum, (ulong)dst_ip };
    }
    return { FilterAction.TX_FORWARD, (uint)new_csum + 1, (ulong)dst_ip };
}

fn HookResult hook_syn_flood_rate_limit(XdpDesc* desc, char* umem_base, uint seed)
{
    char* pkt = umem_base + desc.addr;
    uint l2_off = (read_be16(pkt + 12) == 0x8100) ? 18 : 14;
    if (desc.len < l2_off + 20) return { FilterAction.DROP, 20, 0 };
    char* ip = pkt + l2_off;
    uint ihl = ((uint)ip[0] & 0xF) * 4;
    char proto = ip[9];
    if (proto != 6 || desc.len < l2_off + ihl + 20)
    {
        return { FilterAction.TX_FORWARD, 21, (ulong)proto };
    }
    char* tcp = ip + ihl;
    char flags = tcp[13];
    ushort dport = read_be16(tcp + 2);
    // Drop SYN-only packets on blocked port 23 or high-jitter SYN cookie sample
    if ((flags & 0x12) == 0x02 && (dport == 23 || ((seed & 31) == 31)))
    {
        return { FilterAction.DROP, 22, (ulong)dport };
    }
    return { FilterAction.TX_FORWARD, (uint)dport + (uint)flags, ((ulong)dport << 8) | (ulong)flags };
}

fn HookResult hook_udp_quic_demux(XdpDesc* desc, char* umem_base, uint seed)
{
    char* pkt = umem_base + desc.addr;
    uint l2_off = (read_be16(pkt + 12) == 0x8100) ? 18 : 14;
    char* ip = pkt + l2_off;
    uint ihl = ((uint)ip[0] & 0xF) * 4;
    if (ip[9] != 17 || desc.len < l2_off + ihl + 12)
    {
        return { FilterAction.PASS_LOCAL, 30, 0 };
    }
    char* udp = ip + ihl;
    ushort sport = read_be16(udp);
    ushort dport = read_be16(udp + 2);
    char quic_first = udp[8];
    if (dport == 443 && (quic_first & 0x80) != 0)
    {
        return { FilterAction.REDIRECT_VIP, (uint)sport ^ seed, ((ulong)sport << 16) | (ulong)dport };
    }
    return { FilterAction.TX_FORWARD, (uint)dport, ((ulong)sport << 16) | (ulong)dport };
}

fn HookResult hook_qos_dscp_remark(XdpDesc* desc, char* umem_base, uint seed)
{
    char* pkt = umem_base + desc.addr;
    uint l2_off = (read_be16(pkt + 12) == 0x8100) ? 18 : 14;
    if (desc.len < l2_off + 20) return { FilterAction.DROP, 40, 0 };
    char* ip = pkt + l2_off;
    uint ihl = ((uint)ip[0] & 0xF) * 4;
    char dscp = (ip[1] >> 2) & 0x3F;
    char new_dscp = (dscp == 46) ? 46 : (char)((dscp + (char)(seed & 3)) & 0x3F);
    ip[1] = (new_dscp << 2) | (ip[1] & 0x03);
    write_be16(ip + 10, ipv4_hdr_checksum(ip, ihl));
    return { FilterAction.TX_FORWARD, (uint)new_dscp + 100, (ulong)ip[1] };
}

fn HookResult hook_mirror_sample(XdpDesc* desc, char* umem_base, uint seed)
{
    char* pkt = umem_base + desc.addr;
    uint acc = seed;
    uint sample_len = desc.len < 64 ? desc.len : 64;
    for (uint i = 0; i < sample_len; i++)
    {
        acc = (acc * 16777619) ^ (uint)pkt[i];
    }
    FilterAction act = ((acc & 3) == 0) ? FilterAction.PASS_LOCAL : FilterAction.TX_FORWARD;
    return { act, acc, (ulong)desc.len };
}

PacketHookFn[6] g_hook_table = {
    &hook_l2_vlan_acl,
    &hook_ipv4_checksum_lpm,
    &hook_syn_flood_rate_limit,
    &hook_udp_quic_demux,
    &hook_qos_dscp_remark,
    &hook_mirror_sample,
};
