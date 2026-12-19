module token_map;

const uint MAP_CAP = 1024;
const uint MAP_MASK = MAP_CAP - 1;

enum OrderStatus : char {
    EMPTY,
    PENDING_NEW,
    OPEN,
    PARTIAL,
    REPLACED,
    CANCELED,
    FILLED,
}

struct TokenEntry {
    uint user_ref_num;
    uint orig_ref_num;
    uint leaves_qty;
    uint cum_qty;
    ulong price;
    ulong last_seq;
    char[14] cl_ord_id;
    char side;
    OrderStatus status;
}

struct TokenMap {
    TokenEntry[MAP_CAP] slots;
    uint active_count;
}

fn void map_clear(TokenMap* m) {
    for (uint i = 0; i < MAP_CAP; i++) {
        m.slots[i].user_ref_num = 0;
        m.slots[i].status = OrderStatus.EMPTY;
    }
    m.active_count = 0;
}

fn uint hash_ref(uint ref_num) @inline {
    uint x = ref_num * 0x9E3779B1;
    x ^= x >> 16;
    x *= 0x85EBCA6B;
    return x & MAP_MASK;
}

fn TokenEntry* map_upsert(TokenMap* m, uint user_ref_num) {
    uint idx = hash_ref(user_ref_num);
    for (uint probe = 0; probe < MAP_CAP; probe++) {
        uint slot = (idx + probe) & MAP_MASK;
        if (m.slots[slot].status == OrderStatus.EMPTY) {
            m.slots[slot].user_ref_num = user_ref_num;
            m.active_count++;
            return &m.slots[slot];
        }
        if (m.slots[slot].user_ref_num == user_ref_num) {
            return &m.slots[slot];
        }
    }
    return null;
}

fn TokenEntry* map_find(TokenMap* m, uint user_ref_num) {
    uint idx = hash_ref(user_ref_num);
    for (uint probe = 0; probe < MAP_CAP; probe++) {
        uint slot = (idx + probe) & MAP_MASK;
        if (m.slots[slot].status == OrderStatus.EMPTY) {
            return null;
        }
        if (m.slots[slot].user_ref_num == user_ref_num) {
            return &m.slots[slot];
        }
    }
    return null;
}
