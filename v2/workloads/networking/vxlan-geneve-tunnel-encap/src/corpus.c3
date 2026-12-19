module corpus;
import mem;
import vni_table;

fn void populate_tenants(vni_table::VniTable* tbl) {
    vni_table::table_init(tbl);
    for (uint i = 0; i < 64; i++) {
        vni_table::VniTenant t = {
            .vni = 10000 + i * 137,
            .vrf_id = 10 + (i & 7),
            .bridge_domain = 200 + i,
            .local_vtep_ip = 0x0A010001 + (i & 3),
            .remote_vtep_ip = 0x0A020010 + i,
            .policy_tag = (ushort)(1000 + i * 17),
            .mtu = (i % 2 == 0) ? 1500 : 9000,
            .tunnel_mode = (i % 3 == 0) ? vni_table::TUNNEL_VXLAN : vni_table::TUNNEL_GENEVE,
            .occupied = true
        };
        vni_table::table_insert(tbl, t);
    }
}

fn uint build_inner_frame(char* buf, uint seq, bool vlan_tag) {
    // Dst MAC, Src MAC
    for (uint i = 0; i < 6; i++) {
        buf[i] = (char)(0x02 + i);
        buf[6 + i] = (char)(0x52 + ((seq + i) & 0x3F));
    }
    uint off = 12;
    if (vlan_tag) {
        mem::write_be16(&buf[off], 0x8100);
        mem::write_be16(&buf[off + 2], (ushort)(100 + (seq & 15)));
        off += 4;
    }
    mem::write_be16(&buf[off], 0x0800);
    off += 2;

    uint payload_len = 48 + (seq & 63);
    uint ip_len = 20 + 20 + payload_len;
    buf[off] = 0x45;
    buf[off + 1] = 0;
    mem::write_be16(&buf[off + 2], (ushort)ip_len);
    mem::write_be16(&buf[off + 4], (ushort)(seq + 1));
    mem::write_be16(&buf[off + 6], 0x4000);
    buf[off + 8] = 64;
    buf[off + 9] = (seq % 2 == 0) ? 6 : 17;
    mem::write_be16(&buf[off + 10], 0);
    mem::write_be32(&buf[off + 12], 0xC0A80101 + (seq & 255));
    mem::write_be32(&buf[off + 16], 0xAC100005 + (seq & 63));
    mem::write_be16(&buf[off + 10], mem::ipv4_checksum(&buf[off], 20));

    uint l4 = off + 20;
    mem::write_be16(&buf[l4], (ushort)(10000 + (seq * 13) % 20000));
    mem::write_be16(&buf[l4 + 2], (seq % 2 == 0) ? 443 : 53);
    for (uint k = 4; k < 20 + payload_len; k++) {
        buf[l4 + k] = (char)((seq * 19 + k * 7) & 0xFF);
    }
    return off + ip_len;
}
