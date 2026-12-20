#include "sbe_wire.h"
#include "mdp3_templates.h"
#include "glorp_shim.h"

/* SBE Template Lookup Table (CME MDP 3.0 Schema 1 v9) */
static const SbeTemplateDesc k_template_lut[] = {
    { MDP3_TEMPLATE_SEC_STATUS,    30u,  0u,  0u },
    { MDP3_TEMPLATE_INCR_BOOK,     11u, 32u, 24u },
    { MDP3_TEMPLATE_TRADE_SUMMARY, 11u, 32u, 16u },
    { MDP3_TEMPLATE_INST_DEF_FUT,  72u,  9u,  4u },
};

static const SbeTemplateDesc *lookup_template(uint16_t tid) {
    for (size_t i = 0; i < sizeof(k_template_lut) / sizeof(k_template_lut[0]); i++) {
        if (k_template_lut[i].template_id == tid) {
            return &k_template_lut[i];
        }
    }
    return NULL;
}

typedef struct {
    uint16_t block_len;
    uint8_t num_in_group;
} GroupSize;

static GroupSize read_group_size(SbeSlice *s) {
    GroupSize gs = { 0u, 0u };
    if (s->remaining < 3u) {
        s->cursor = NULL;
        s->remaining = 0u;
        return gs;
    }
    gs.block_len = sbe_u16(s->cursor);
    gs.num_in_group = s->cursor[2];
    *s = sbe_advance(*s, 3u);
    return gs;
}

static int decode_inst_def_fut(MarketFeedState *st, SbeSlice s, uint16_t block_len, const SbeTemplateDesc *desc) {
    if (s.remaining < block_len) return -1;
    const uint8_t *root = s.cursor;
    int32_t sec_id = sbe_i32(root + 0);
    int64_t min_tick = sbe_i64(root + 4);
    int64_t ref_px = sbe_i64(root + 12);
    int32_t mult = sbe_i32(root + 20);
    int8_t depth = sbe_i8(root + 24);
    InstrumentState *inst = mdp3_find_or_add_inst(st, sec_id);
    if (inst) {
        inst->min_tick = min_tick;
        inst->ref_price = ref_px;
        inst->contract_mult = mult;
        inst->max_depth = depth;
        memcpy(inst->symbol, root + 26, 20);
    }
    s = sbe_advance(s, block_len);

    /* Group 1: Events */
    GroupSize g1 = read_group_size(&s);
    if (!s.cursor || g1.block_len < desc->group1_min_len) return -1;
    for (uint8_t i = 0; i < g1.num_in_group; i++) {
        if (s.remaining < g1.block_len) return -1;
        uint8_t evt_type = s.cursor[0];
        uint64_t evt_time = sbe_u64(s.cursor + 1);
        st->order_id_checksum ^= (uint64_t)evt_type + evt_time;
        s = sbe_advance(s, g1.block_len);
    }

    /* Group 2: MDFeedTypes */
    GroupSize g2 = read_group_size(&s);
    if (!s.cursor || g2.block_len < desc->group2_min_len) return -1;
    for (uint8_t i = 0; i < g2.num_in_group; i++) {
        if (s.remaining < g2.block_len) return -1;
        int8_t md_depth = sbe_i8(s.cursor + 3);
        if (inst && md_depth > 0 && md_depth <= MDP3_BOOK_DEPTH) {
            inst->max_depth = md_depth;
        }
        s = sbe_advance(s, g2.block_len);
    }
    return 0;
}

static int decode_incr_book(MarketFeedState *st, SbeSlice s, uint16_t block_len, const SbeTemplateDesc *desc) {
    if (s.remaining < block_len) return -1;
    uint64_t transact_time = sbe_u64(s.cursor + 0);
    uint8_t match_ind = s.cursor[8];
    st->order_id_checksum ^= transact_time ^ ((uint64_t)match_ind << 56);
    s = sbe_advance(s, block_len);

    GroupSize g1 = read_group_size(&s);
    if (!s.cursor || g1.block_len < desc->group1_min_len) return -1;
    for (uint8_t i = 0; i < g1.num_in_group; i++) {
        if (s.remaining < g1.block_len) return -1;
        const uint8_t *e = s.cursor;
        int64_t px = sbe_i64(e + 0);
        int32_t qty = sbe_i32(e + 8);
        int32_t sec_id = sbe_i32(e + 12);
        uint32_t rpt_seq = sbe_u32(e + 16);
        int32_t num_orders = sbe_i32(e + 20);
        uint8_t lvl = e[24];
        uint8_t action = e[25];
        uint8_t etype = e[26];

        InstrumentState *inst = mdp3_find_or_add_inst(st, sec_id);
        if (inst) {
            mdp3_apply_book_entry(inst, action, etype, lvl, px, qty, num_orders, rpt_seq);
        }
        s = sbe_advance(s, g1.block_len);
    }

    GroupSize g2 = read_group_size(&s);
    if (!s.cursor || g2.block_len < desc->group2_min_len) return -1;
    for (uint8_t i = 0; i < g2.num_in_group; i++) {
        if (s.remaining < g2.block_len) return -1;
        uint64_t oid = sbe_u64(s.cursor + 0);
        uint64_t prio = sbe_u64(s.cursor + 8);
        int32_t disp_qty = sbe_i32(s.cursor + 16);
        int8_t o_act = sbe_i8(s.cursor + 21);
        st->order_id_checksum = (st->order_id_checksum * 1099511628211ULL) ^ oid ^ prio ^ (uint64_t)(int64_t)disp_qty ^ (uint64_t)(int64_t)o_act;
        s = sbe_advance(s, g2.block_len);
    }
    return 0;
}

static int decode_trade_summary(MarketFeedState *st, SbeSlice s, uint16_t block_len, const SbeTemplateDesc *desc) {
    if (s.remaining < block_len) return -1;
    uint64_t transact_time = sbe_u64(s.cursor + 0);
    st->order_id_checksum ^= transact_time;
    s = sbe_advance(s, block_len);

    GroupSize g1 = read_group_size(&s);
    if (!s.cursor || g1.block_len < desc->group1_min_len) return -1;
    for (uint8_t i = 0; i < g1.num_in_group; i++) {
        if (s.remaining < g1.block_len) return -1;
        const uint8_t *e = s.cursor;
        int64_t px = sbe_i64(e + 0);
        int32_t qty = sbe_i32(e + 8);
        int32_t sec_id = sbe_i32(e + 12);
        uint32_t rpt_seq = sbe_u32(e + 16);
        uint8_t aggressor = e[24];
        InstrumentState *inst = mdp3_find_or_add_inst(st, sec_id);
        if (inst && qty > 0) {
            inst->total_trade_qty += (uint64_t)qty;
            inst->total_trade_notional += (px / 1000000LL) * (int64_t)qty;
            inst->trade_count++;
            inst->last_rpt_seq = rpt_seq;
            st->order_id_checksum ^= (uint64_t)aggressor << 8;
        }
        s = sbe_advance(s, g1.block_len);
    }

    GroupSize g2 = read_group_size(&s);
    if (!s.cursor || g2.block_len < desc->group2_min_len) return -1;
    for (uint8_t i = 0; i < g2.num_in_group; i++) {
        if (s.remaining < g2.block_len) return -1;
        uint64_t oid = sbe_u64(s.cursor + 0);
        int32_t last_qty = sbe_i32(s.cursor + 8);
        st->order_id_checksum ^= oid ^ (uint64_t)(int64_t)last_qty;
        s = sbe_advance(s, g2.block_len);
    }
    return 0;
}

static int decode_sec_status(MarketFeedState *st, SbeSlice s, uint16_t block_len) {
    if (s.remaining < block_len) return -1;
    int32_t sec_id = sbe_i32(s.cursor + 20);
    uint8_t status = s.cursor[27];
    int8_t halt = sbe_i8(s.cursor + 28);
    InstrumentState *inst = mdp3_find_or_add_inst(st, sec_id);
    if (inst) {
        inst->trading_status = status;
        st->order_id_checksum ^= (uint64_t)(int64_t)halt;
    }
    return 0;
}

int mdp3_decode_packet(MarketFeedState *st, const uint8_t *pkt, uint32_t pkt_len) {
    if (pkt_len < 12u) {
        st->decode_errors++;
        return -1;
    }
    uint32_t seq = sbe_u32(pkt + 0);
    uint64_t send_time = sbe_u64(pkt + 4);
    if (seq != st->expected_pkt_seq) {
        st->seq_gaps++;
    }
    st->expected_pkt_seq = seq + 1u;
    st->last_sending_time = send_time;
    st->packets_decoded++;

    SbeSlice s = { pkt + 12u, pkt_len - 12u };
    while (s.remaining >= 10u) {
        uint16_t msg_size = sbe_u16(s.cursor + 0);
        if (msg_size < 10u || msg_size > s.remaining) {
            st->decode_errors++;
            return -1;
        }
        uint16_t block_len = sbe_u16(s.cursor + 2);
        uint16_t template_id = sbe_u16(s.cursor + 4);
        uint16_t schema_id = sbe_u16(s.cursor + 6);
        (void)schema_id;

        const SbeTemplateDesc *desc = lookup_template(template_id);
        SbeSlice msg_body = { s.cursor + 10u, (uint32_t)(msg_size - 10u) };
        int rc = 0;
        if (!desc || block_len < desc->min_block_len) {
            st->decode_errors++;
            rc = -1;
        } else if (template_id == MDP3_TEMPLATE_INST_DEF_FUT) {
            rc = decode_inst_def_fut(st, msg_body, block_len, desc);
        } else if (template_id == MDP3_TEMPLATE_INCR_BOOK) {
            rc = decode_incr_book(st, msg_body, block_len, desc);
        } else if (template_id == MDP3_TEMPLATE_TRADE_SUMMARY) {
            rc = decode_trade_summary(st, msg_body, block_len, desc);
        } else if (template_id == MDP3_TEMPLATE_SEC_STATUS) {
            rc = decode_sec_status(st, msg_body, block_len);
        }
        if (rc != 0) {
            st->decode_errors++;
            return -1;
        }
        st->messages_decoded++;
        s = sbe_advance(s, msg_size);
    }
    return 0;
}

static size_t emit_sbe_header(uint8_t *dst, uint16_t msg_size, uint16_t block_len, uint16_t tid) {
    sbe_put_u16(dst + 0, msg_size);
    sbe_put_u16(dst + 2, block_len);
    sbe_put_u16(dst + 4, tid);
    sbe_put_u16(dst + 6, 1u);
    sbe_put_u16(dst + 8, 9u);
    return 10u;
}

size_t mdp3_generate_packet_stream(uint8_t *buf, size_t cap, uint64_t seed, uint32_t num_packets) {
    static const int32_t k_sec_ids[8] = { 42001, 42002, 42003, 42004, 42005, 42006, 42007, 42008 };
    static const int64_t k_base_px[8] = {
        5425000000000LL, 19850000000000LL, 4120000000000LL, 234500000000LL,
        112343750000LL,  68950000000LL,    74250000000LL,   2850000000000LL
    };
    static const char *k_syms[8] = { "ESZ6", "NQZ6", "YMZ6", "RTYZ6", "ZNZ6", "CLZ6", "6EZ6", "GCZ6" };

    uint64_t rng = seed;
    size_t pos = 0;

    /* Packet 1: Security Definitions (Template 54) + Security Status (Template 30) */
    for (uint32_t pkt_idx = 0; pkt_idx < num_packets; pkt_idx++) {
        if (pos + 1024u > cap) break;
        size_t pkt_start = pos;
        /* Packet len placeholder: 4 bytes len prefix for stream framing + 12 bytes MDP packet header */
        pos += 4u;
        sbe_put_u32(buf + pos + 0, pkt_idx + 1u);
        sbe_put_u64(buf + pos + 4, 1790000000000000000ULL + (uint64_t)pkt_idx * 125000ULL);
        pos += 12u;

        if (pkt_idx == 0) {
            for (int s = 0; s < 8; s++) {
                uint16_t b_len = 72u;
                uint16_t g1_b = 9u, g1_n = 2u;
                uint16_t g2_b = 4u, g2_n = 2u;
                uint16_t msg_sz = (uint16_t)(10u + b_len + 3u + g1_b * g1_n + 3u + g2_b * g2_n);
                uint8_t *m = buf + pos;
                memset(m, 0, msg_sz);
                emit_sbe_header(m, msg_sz, b_len, MDP3_TEMPLATE_INST_DEF_FUT);
                uint8_t *r = m + 10u;
                sbe_put_i32(r + 0, k_sec_ids[s]);
                sbe_put_i64(r + 4, 250000000LL);
                sbe_put_i64(r + 12, k_base_px[s]);
                sbe_put_i32(r + 20, 50);
                r[24] = 10;
                memcpy(r + 26, k_syms[s], 4);
                uint8_t *g1 = r + b_len;
                sbe_put_u16(g1, g1_b);
                g1[2] = (uint8_t)g1_n;
                for (uint8_t k = 0; k < g1_n; k++) {
                    g1[3 + k * g1_b] = (uint8_t)(5 + k);
                    sbe_put_u64(g1 + 3 + k * g1_b + 1, 1790000000000000000ULL + k * 1000ULL);
                }
                uint8_t *g2 = g1 + 3u + g1_b * g1_n;
                sbe_put_u16(g2, g2_b);
                g2[2] = (uint8_t)g2_n;
                g2[3 + 3] = 10;
                g2[3 + g2_b + 3] = 2;
                pos += msg_sz;
            }
        } else if ((pkt_idx % 25u) == 1u) {
            /* Template 30 SecurityStatus */
            uint16_t b_len = 30u;
            uint16_t msg_sz = (uint16_t)(10u + b_len);
            uint8_t *m = buf + pos;
            memset(m, 0, msg_sz);
            emit_sbe_header(m, msg_sz, b_len, MDP3_TEMPLATE_SEC_STATUS);
            sbe_put_u64(m + 10u, 1790000000000000000ULL + pkt_idx * 500ULL);
            sbe_put_i32(m + 10u + 20u, k_sec_ids[pkt_idx & 7u]);
            m[10u + 27u] = 17; /* Ready to trade */
            m[10u + 28u] = 0;
            pos += msg_sz;
        } else {
            /* Template 46 IncrementalRefreshBook */
            uint16_t b_len = 11u;
            uint8_t n_md = (uint8_t)(2u + (glorp_splitmix64(&rng) % 5u));
            uint8_t n_oid = (uint8_t)(1u + (glorp_splitmix64(&rng) & 3u));
            uint16_t g1_b = 32u, g2_b = 24u;
            uint16_t msg_sz = (uint16_t)(10u + b_len + 3u + n_md * g1_b + 3u + n_oid * g2_b);
            uint8_t *m = buf + pos;
            memset(m, 0, msg_sz);
            emit_sbe_header(m, msg_sz, b_len, MDP3_TEMPLATE_INCR_BOOK);
            sbe_put_u64(m + 10u, 1790000000000000000ULL + pkt_idx * 10000ULL);
            m[18] = 0x81u;

            uint8_t *g1 = m + 10u + b_len;
            sbe_put_u16(g1, g1_b);
            g1[2] = n_md;
            for (uint8_t i = 0; i < n_md; i++) {
                uint64_t u = glorp_splitmix64(&rng);
                uint32_t s_idx = (uint32_t)(u & 7u);
                uint8_t lvl = (uint8_t)(1u + ((u >> 3) % 10u));
                uint8_t act = (uint8_t)((pkt_idx < 30u) ? MD_ACTION_NEW : ((u >> 8) % 6u));
                uint8_t etype = (uint8_t)((u & 0x1000u) ? '0' : '1');
                if ((u & 0x2000u) && lvl <= 2) etype = (etype == '0') ? 'E' : 'F';
                int64_t px_off = (int64_t)((int32_t)lvl) * 250000000LL * ((etype == '0' || etype == 'E') ? -1LL : 1LL);
                uint8_t *e = g1 + 3u + i * g1_b;
                sbe_put_i64(e + 0, k_base_px[s_idx] + px_off);
                sbe_put_i32(e + 8, (int32_t)(1u + ((u >> 16) % 150u)));
                sbe_put_i32(e + 12, k_sec_ids[s_idx]);
                sbe_put_u32(e + 16, pkt_idx * 8u + i);
                sbe_put_i32(e + 20, (int32_t)(1u + ((u >> 24) % 18u)));
                e[24] = lvl;
                e[25] = act;
                e[26] = etype;
            }

            uint8_t *g2 = g1 + 3u + n_md * g1_b;
            sbe_put_u16(g2, g2_b);
            g2[2] = n_oid;
            for (uint8_t i = 0; i < n_oid; i++) {
                uint64_t u = glorp_splitmix64(&rng);
                uint8_t *e = g2 + 3u + i * g2_b;
                sbe_put_u64(e + 0, 900000000ULL + u);
                sbe_put_u64(e + 8, pkt_idx * 100ULL + i);
                sbe_put_i32(e + 16, (int32_t)(1 + (u & 63u)));
                e[21] = (uint8_t)(u & 3u);
            }
            pos += msg_sz;

            if ((pkt_idx & 3u) == 0u) {
                /* Also bundle a Trade Summary (Template 48) in same UDP packet */
                uint8_t nt = 2u;
                uint16_t t_sz = (uint16_t)(10u + 11u + 3u + nt * 32u + 3u + 2u * 16u);
                uint8_t *tm = buf + pos;
                memset(tm, 0, t_sz);
                emit_sbe_header(tm, t_sz, 11u, MDP3_TEMPLATE_TRADE_SUMMARY);
                sbe_put_u64(tm + 10u, 1790000000000000000ULL + pkt_idx * 10000ULL + 50ULL);
                uint8_t *tg1 = tm + 21u;
                sbe_put_u16(tg1, 32u);
                tg1[2] = nt;
                for (uint8_t i = 0; i < nt; i++) {
                    uint64_t u = glorp_splitmix64(&rng);
                    uint32_t s_idx = (uint32_t)(u & 7u);
                    uint8_t *e = tg1 + 3u + i * 32u;
                    sbe_put_i64(e + 0, k_base_px[s_idx]);
                    sbe_put_i32(e + 8, (int32_t)(1u + (u % 40u)));
                    sbe_put_i32(e + 12, k_sec_ids[s_idx]);
                    sbe_put_u32(e + 16, pkt_idx * 8u + 7u + i);
                    e[24] = (uint8_t)(1u + (u & 1u));
                }
                uint8_t *tg2 = tg1 + 3u + nt * 32u;
                sbe_put_u16(tg2, 16u);
                tg2[2] = 2u;
                for (uint8_t i = 0; i < 2u; i++) {
                    sbe_put_u64(tg2 + 3u + i * 16u, 70000000ULL + pkt_idx * 4u + i);
                    sbe_put_i32(tg2 + 3u + i * 16u + 8u, 5 + i);
                }
                pos += t_sz;
            }
        }

        uint32_t pkt_len = (uint32_t)(pos - (pkt_start + 4u));
        sbe_put_u32(buf + pkt_start, pkt_len);
    }
    return pos;
}
