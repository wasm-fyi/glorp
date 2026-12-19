module vni_table;

const uint TABLE_CAP = 128;
const char TUNNEL_VXLAN = 1;
const char TUNNEL_GENEVE = 2;

struct VniTenant {
    uint vni;
    uint vrf_id;
    uint bridge_domain;
    uint local_vtep_ip;
    uint remote_vtep_ip;
    ushort policy_tag;
    ushort mtu;
    char tunnel_mode;
    bool occupied;
}

struct VniTable {
    VniTenant[TABLE_CAP] slots;
    uint count;
}

fn void table_init(VniTable* t) {
    for (uint i = 0; i < TABLE_CAP; i++) {
        t.slots[i].occupied = false;
    }
    t.count = 0;
}

fn uint hash_vni(uint vni) {
    uint x = vni * 0x9E3779B1;
    x ^= x >> 16;
    return x & (TABLE_CAP - 1);
}

fn bool table_insert(VniTable* t, VniTenant entry) {
    uint idx = hash_vni(entry.vni);
    for (uint probe = 0; probe < TABLE_CAP; probe++) {
        uint pos = (idx + probe) & (TABLE_CAP - 1);
        if (!t.slots[pos].occupied || t.slots[pos].vni == entry.vni) {
            if (!t.slots[pos].occupied) t.count++;
            t.slots[pos] = entry;
            t.slots[pos].occupied = true;
            return true;
        }
    }
    return false;
}

fn VniTenant* table_lookup(VniTable* t, uint vni) {
    uint idx = hash_vni(vni);
    for (uint probe = 0; probe < TABLE_CAP; probe++) {
        uint pos = (idx + probe) & (TABLE_CAP - 1);
        if (!t.slots[pos].occupied) return null;
        if (t.slots[pos].vni == vni) return &t.slots[pos];
    }
    return null;
}
