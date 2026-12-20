module fst;

const uint MAX_KEY_LEN    = 64;
const uint MAX_ARCS_STATE = 256;
const uint FST_BYTE_CAP   = 262144;
const uint STATE_HASH_CAP = 32768; // power of 2
const uint MAX_NODES_META = 16384;

// Compiled arc flags
const char ARC_HAS_OUTPUT   = 0x01;
const char ARC_TARGET_STOP  = 0x02;

struct UncompiledArc {
    char label;
    uint target_addr;
    ulong output;
}

struct UncompiledNode {
    bool is_final;
    ulong final_output;
    uint num_arcs;
    UncompiledArc[MAX_ARCS_STATE] arcs;
}

// Descriptor for deduplicating frozen states (suffix sharing)
struct NodeMeta {
    uint byte_addr;
    uint byte_len;
    ulong sig_hash;
}

struct StateHashSlot {
    ulong sig_hash;
    uint meta_idx; // +1 (0 = empty)
}

struct FstBuilder {
    UncompiledNode[MAX_KEY_LEN + 1] frontier;
    char[MAX_KEY_LEN] prev_key;
    uint prev_len;

    char[FST_BYTE_CAP] bytes;
    uint byte_pos;

    NodeMeta[MAX_NODES_META] metas;
    uint meta_count;
    StateHashSlot[STATE_HASH_CAP] dedup;

    uint root_addr;
    uint total_states_frozen;
    uint dedup_hits;
    bool has_prev;
}

FstBuilder g_fst;

fn ulong fnv_mix(ulong h, ulong v) @inline {
    return (h ^ v) * 1099511628211;
}

fn uint common_prefix_simd(char* a, uint alen, char* b, uint blen) {
    uint min_len = alen < blen ? alen : blen;
    uint i = 0;
    while (i + 16 <= min_len) {
        char[<16>] va = *(char[<16>]*)(a + i);
        char[<16>] vb = *(char[<16>]*)(b + i);
        // Compare bytewise using vector xor + lane check
        char[<16>] diff = va ^ vb;
        ulong[<2>] d64 = *(ulong[<2>]*)&diff;
        if (d64[0] != 0 || d64[1] != 0) {
            for (uint k = 0; k < 16; k++) {
                if (a[i + k] != b[i + k]) return i + k;
            }
        }
        i += 16;
    }
    while (i < min_len && a[i] == b[i]) i++;
    return i;
}

fn void write_varint(ulong v) @inline {
    while (v >= 0x80) {
        g_fst.bytes[g_fst.byte_pos++] = (char)((v & 0x7F) | 0x80);
        v >>= 7;
    }
    g_fst.bytes[g_fst.byte_pos++] = (char)(v & 0x7F);
}

fn ulong read_varint(char* buf, uint* pos) @inline {
    ulong res = 0;
    uint shift = 0;
    while (true) {
        char b = buf[(*pos)++];
        res |= (ulong)(b & 0x7F) << shift;
        if ((b & 0x80) == 0) break;
        shift += 7;
    }
    return res;
}

fn ulong hash_node(UncompiledNode* n) {
    ulong h = 14695981039346656037;
    h = fnv_mix(h, n.is_final ? 1 : 0);
    h = fnv_mix(h, n.final_output);
    h = fnv_mix(h, (ulong)n.num_arcs);
    for (uint i = 0; i < n.num_arcs; i++) {
        h = fnv_mix(h, (ulong)n.arcs[i].label);
        h = fnv_mix(h, (ulong)n.arcs[i].target_addr);
        h = fnv_mix(h, n.arcs[i].output);
    }
    return h;
}

// Compile node into byte stream (unless an identical frozen state already exists)
// Format at returned byte_addr:
//   [header: u8] bit7 = is_final, bits 0..6 = num_arcs (if 127, followed by varint num_arcs)
//   [if is_final]: varint final_output
//   for each arc:
//     [flags: u8] (bit0 = has_output, bit1 = target_is_stop_sentinel_0)
//     [label: u8]
//     [if has_output]: varint arc.output
//     [if !target_is_stop]: varint arc.target_addr
fn uint compile_node(UncompiledNode* n) {
    g_fst.total_states_frozen++;

    // Special empty final state sentinel: addr = 0 (is_final=true, final_output=0, num_arcs=0)
    if (n.is_final && n.final_output == 0 && n.num_arcs == 0) {
        return 0;
    }

    ulong sig = hash_node(n);
    uint start_pos = g_fst.byte_pos;

    // Serialize node into bytes[start_pos..]
    uint header_cnt = n.num_arcs < 127 ? n.num_arcs : 127;
    char hdr = (char)(header_cnt | (n.is_final ? 0x80 : 0));
    g_fst.bytes[g_fst.byte_pos++] = hdr;
    if (n.num_arcs >= 127) {
        write_varint((ulong)n.num_arcs);
    }
    if (n.is_final) {
        write_varint(n.final_output);
    }
    for (uint i = 0; i < n.num_arcs; i++) {
        UncompiledArc* a = &n.arcs[i];
        char flags = 0;
        if (a.output != 0) flags |= ARC_HAS_OUTPUT;
        if (a.target_addr == 0) flags |= ARC_TARGET_STOP;
        g_fst.bytes[g_fst.byte_pos++] = flags;
        g_fst.bytes[g_fst.byte_pos++] = a.label;
        if (a.output != 0) write_varint(a.output);
        if (a.target_addr != 0) write_varint((ulong)a.target_addr);
    }
    uint blen = g_fst.byte_pos - start_pos;

    // Deduplicate against compiled state hash table (suffix sharing!)
    uint slot = (uint)(sig & (STATE_HASH_CAP - 1));
    while (true) {
        StateHashSlot* s = &g_fst.dedup[slot];
        if (s.meta_idx == 0) {
            uint mid = g_fst.meta_count++;
            g_fst.metas[mid] = { .byte_addr = start_pos, .byte_len = blen, .sig_hash = sig };
            s.sig_hash = sig;
            s.meta_idx = mid + 1;
            return start_pos;
        }
        NodeMeta* m = &g_fst.metas[s.meta_idx - 1];
        if (m.sig_hash == sig && m.byte_len == blen) {
            bool eq = true;
            for (uint k = 0; k < blen; k++) {
                if (g_fst.bytes[m.byte_addr + k] != g_fst.bytes[start_pos + k]) {
                    eq = false;
                    break;
                }
            }
            if (eq) {
                g_fst.byte_pos = start_pos; // rollback duplicate serialized state
                g_fst.dedup_hits++;
                return m.byte_addr;
            }
        }
        slot = (slot + 1) & (STATE_HASH_CAP - 1);
    }
}

fn void clear_uncompiled_node(UncompiledNode* n) @inline {
    n.is_final = false;
    n.final_output = 0;
    n.num_arcs = 0;
}

fn void fst_init() {
    g_fst.prev_len = 0;
    g_fst.byte_pos = 1; // address 0 reserved for empty final sentinel!
    g_fst.bytes[0] = (char)0x80; // is_final=true, num_arcs=0, final_output=0
    g_fst.meta_count = 0;
    g_fst.root_addr = 0;
    g_fst.total_states_frozen = 0;
    g_fst.dedup_hits = 0;
    g_fst.has_prev = false;

    for (uint i = 0; i <= MAX_KEY_LEN; i++) {
        clear_uncompiled_node(&g_fst.frontier[i]);
    }
    for (uint i = 0; i < STATE_HASH_CAP; i++) {
        g_fst.dedup[i].meta_idx = 0;
    }
}

fn void freeze_tail(uint down_to_idx) {
    uint limit = g_fst.prev_len;
    for (uint i = limit; i >= down_to_idx; i--) {
        UncompiledNode* cur = &g_fst.frontier[i];
        uint compiled_addr = compile_node(cur);
        clear_uncompiled_node(cur);

        if (i > 0) {
            UncompiledNode* parent = &g_fst.frontier[i - 1];
            parent.arcs[parent.num_arcs - 1].target_addr = compiled_addr;
        }
        if (i == 0) break;
    }
}

fn void fst_add(char* key, uint len, ulong value) {
    if (!g_fst.has_prev) {
        g_fst.has_prev = true;
    }

    uint plen = common_prefix_simd(&g_fst.prev_key[0], g_fst.prev_len, key, len);
    if (g_fst.prev_len >= plen + 1) {
        freeze_tail(plen + 1);
    }

    // Create new frontier nodes for suffix of `key` after `plen`
    for (uint i = plen + 1; i <= len; i++) {
        clear_uncompiled_node(&g_fst.frontier[i]);
    }

    for (uint i = plen; i < len; i++) {
        UncompiledNode* n = &g_fst.frontier[i];
        n.arcs[n.num_arcs++] = {
            .label = key[i],
            .target_addr = 0,
            .output = 0,
        };
    }

    // Push output monoid along shared prefix [0 .. plen)
    ulong rem = value;
    for (uint i = 0; i < plen; i++) {
        UncompiledNode* n = &g_fst.frontier[i];
        UncompiledArc* arc = &n.arcs[n.num_arcs - 1];
        ulong common = arc.output < rem ? arc.output : rem;
        ulong push_delta = arc.output - common;
        arc.output = common;

        if (push_delta != 0) {
            UncompiledNode* child = &g_fst.frontier[i + 1];
            if (child.is_final) {
                child.final_output += push_delta;
            }
            for (uint a = 0; a < child.num_arcs; a++) {
                child.arcs[a].output += push_delta;
            }
        }
        rem -= common;
    }

    if (len == plen) {
        // Only occurs for empty key or exact duplicate; set final output
        g_fst.frontier[len].is_final = true;
        g_fst.frontier[len].final_output = rem;
    } else {
        // Put remaining output on the first new arc at `plen`
        UncompiledNode* branch = &g_fst.frontier[plen];
        branch.arcs[branch.num_arcs - 1].output = rem;
        g_fst.frontier[len].is_final = true;
        g_fst.frontier[len].final_output = 0;
    }

    for (uint i = 0; i < len; i++) g_fst.prev_key[i] = key[i];
    g_fst.prev_len = len;
}

fn uint fst_finish() {
    if (!g_fst.has_prev) {
        g_fst.root_addr = 0;
        return 0;
    }
    freeze_tail(1);
    g_fst.root_addr = compile_node(&g_fst.frontier[0]);
    clear_uncompiled_node(&g_fst.frontier[0]);
    return g_fst.root_addr;
}

fn bool fst_get(char* key, uint len, ulong* out_val) {
    uint addr = g_fst.root_addr;
    ulong acc = 0;

    for (uint i = 0; i < len; i++) {
        if (addr == 0) return false;
        uint pos = addr;
        char hdr = g_fst.bytes[pos++];
        uint num_arcs = (uint)(hdr & 0x7F);
        if (num_arcs == 127) num_arcs = (uint)read_varint(&g_fst.bytes[0], &pos);
        if ((hdr & 0x80) != 0) {
            (void)read_varint(&g_fst.bytes[0], &pos);
        }

        char target_ch = key[i];
        bool matched = false;
        for (uint a = 0; a < num_arcs; a++) {
            char flags = g_fst.bytes[pos++];
            char lbl = g_fst.bytes[pos++];
            ulong out = (flags & ARC_HAS_OUTPUT) != 0 ? read_varint(&g_fst.bytes[0], &pos) : 0;
            uint tgt = (flags & ARC_TARGET_STOP) != 0 ? 0 : (uint)read_varint(&g_fst.bytes[0], &pos);

            if (lbl == target_ch) {
                acc += out;
                addr = tgt;
                matched = true;
                break;
            }
            if (lbl > target_ch) break;
        }
        if (!matched) return false;
    }

    if (addr == 0) {
        *out_val = acc;
        return true;
    }
    uint pos = addr;
    char hdr = g_fst.bytes[pos++];
    if ((hdr & 0x80) == 0) return false;
    uint num_arcs = (uint)(hdr & 0x7F);
    if (num_arcs == 127) num_arcs = (uint)read_varint(&g_fst.bytes[0], &pos);
    ulong f_out = read_varint(&g_fst.bytes[0], &pos);
    *out_val = acc + f_out;
    return true;
}

fn void dfs_subtree(uint addr, ulong acc, uint* out_cnt, ulong* out_sum) {
    if (addr == 0) {
        (*out_cnt)++;
        *out_sum += acc;
        return;
    }
    uint pos = addr;
    char hdr = g_fst.bytes[pos++];
    uint num_arcs = (uint)(hdr & 0x7F);
    if (num_arcs == 127) num_arcs = (uint)read_varint(&g_fst.bytes[0], &pos);
    if ((hdr & 0x80) != 0) {
        ulong f_out = read_varint(&g_fst.bytes[0], &pos);
        (*out_cnt)++;
        *out_sum += acc + f_out;
    }
    for (uint a = 0; a < num_arcs; a++) {
        char flags = g_fst.bytes[pos++];
        (void)g_fst.bytes[pos++]; // label
        ulong out = (flags & ARC_HAS_OUTPUT) != 0 ? read_varint(&g_fst.bytes[0], &pos) : 0;
        uint tgt = (flags & ARC_TARGET_STOP) != 0 ? 0 : (uint)read_varint(&g_fst.bytes[0], &pos);
        dfs_subtree(tgt, acc + out, out_cnt, out_sum);
    }
}

fn void fst_prefix_aggregate(char* prefix, uint plen, uint* out_cnt, ulong* out_sum) {
    *out_cnt = 0;
    *out_sum = 0;
    uint addr = g_fst.root_addr;
    ulong acc = 0;

    for (uint i = 0; i < plen; i++) {
        if (addr == 0) return;
        uint pos = addr;
        char hdr = g_fst.bytes[pos++];
        uint num_arcs = (uint)(hdr & 0x7F);
        if (num_arcs == 127) num_arcs = (uint)read_varint(&g_fst.bytes[0], &pos);
        if ((hdr & 0x80) != 0) {
            (void)read_varint(&g_fst.bytes[0], &pos);
        }
        char target_ch = prefix[i];
        bool matched = false;
        for (uint a = 0; a < num_arcs; a++) {
            char flags = g_fst.bytes[pos++];
            char lbl = g_fst.bytes[pos++];
            ulong out = (flags & ARC_HAS_OUTPUT) != 0 ? read_varint(&g_fst.bytes[0], &pos) : 0;
            uint tgt = (flags & ARC_TARGET_STOP) != 0 ? 0 : (uint)read_varint(&g_fst.bytes[0], &pos);
            if (lbl == target_ch) {
                acc += out;
                addr = tgt;
                matched = true;
                break;
            }
            if (lbl > target_ch) break;
        }
        if (!matched) return;
    }

    dfs_subtree(addr, acc, out_cnt, out_sum);
}
