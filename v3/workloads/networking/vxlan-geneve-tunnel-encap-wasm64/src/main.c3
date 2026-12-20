module main;
import mem;
import vni_table;
import geneve;
import corpus;

vni_table::VniTable g_tenants;
char[512] g_inner;
char[1024] g_pkt_a;
char[1024] g_pkt_b;
char[1024] g_pkt_c;

fn ulong benchmark() @export("benchmark") {
    corpus::populate_tenants(&g_tenants);

    ulong hash = 14695981039346656037UL;
    uint ok_ops = 0;
    uint err_ops = 0;

    for (uint i = 0; i < 128; i++) {
        uint vni = 10000 + (i & 63) * 137;
        vni_table::VniTenant* tenant = vni_table::table_lookup(&g_tenants, vni);
        if (tenant == null) {
            err_ops++;
            continue;
        }

        uint inner_len = corpus::build_inner_frame(&g_inner[0], i, (i % 3) == 0);

        // 1. Encap inner Ethernet frame into VXLAN, parse VXLAN header back
        uint vxlan_len = geneve::encap_vxlan(tenant, &g_inner[0], inner_len, (i % 2) == 0, &g_pkt_a[0]);
        geneve::VxlanHeader vh;
        if (geneve::parse_vxlan(&g_pkt_a[28], vxlan_len - 28, &vh) == geneve::ERR_OK) {
            ok_ops++;
            hash = (hash ^ (ulong)vh.vni ^ ((ulong)vh.gbp_id << 24)) * 1099511628211UL;
        }

        // 2. Encap as Geneve with 3 TLV options, then translate Geneve -> Geneve transit hop
        uint gen_len = geneve::encap_geneve(tenant, &g_inner[0], inner_len, 0x1000 + i, (i % 4) == 0, &g_pkt_a[0]);
        uint hop_len = 0;
        if (geneve::translate_geneve_packet(&g_tenants, &g_pkt_a[0], gen_len, 0xAA00 + i, false, &g_pkt_b[0], &hop_len) == geneve::ERR_OK) {
            ok_ops++;
            hash = mem::simd_hash_bytes(hash, &g_pkt_b[0], hop_len);
        }

        // 3. Translate Geneve -> VXLAN-GBP
        uint vxlan2_len = 0;
        if (geneve::translate_geneve_packet(&g_tenants, &g_pkt_b[0], hop_len, 0, true, &g_pkt_c[0], &vxlan2_len) == geneve::ERR_OK) {
            ok_ops++;
            hash = mem::simd_hash_bytes(hash, &g_pkt_c[0], vxlan2_len);
        }

        // 4. Inject unknown critical Geneve TLV option every 8th packet -> MUST reject
        if ((i & 7) == 0) {
            // Mutate option 2's class to unknown 0xFF99 with critical bit 0x80 already/explicitly set
            mem::write_be16(&g_pkt_b[28 + 8 + 8], 0xFF99);
            g_pkt_b[28 + 8 + 8 + 2] = 0x81;
            uint drop_len = 0;
            int rc = geneve::translate_geneve_packet(&g_tenants, &g_pkt_b[0], hop_len, 0, true, &g_pkt_c[0], &drop_len);
            if (rc == geneve::ERR_UNKNOWN_CRITICAL_OPT) {
                err_ops++;
            } else {
                return 0xDEAD0001UL;
            }
        }
    }

    hash = (hash ^ ((ulong)ok_ops << 16) ^ (ulong)err_ops) * 1099511628211UL;
    return hash;
}
