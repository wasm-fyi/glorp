#include "fix44.h"

static bool verify_fix_kat(void) {
    uint8_t frame[1024];
    FixParsedMsg msg;

    // 1. Valid MarketDataSnapshotFullRefresh with repeating MDEntries
    size_t len = fix_build_md_snapshot(frame, sizeof(frame), 101, 7);
    if (fix_parse_frame(frame, len, &msg) != FIX_OK) return false;
    if (msg.msg_type != 'W' || msg.seq_num != 101 || msg.num_md_entries != 12) return false;

    // 2. Corrupted CheckSum byte must fail with FIX_ERR_CHECKSUM
    uint8_t bad_cs[1024];
    memcpy(bad_cs, frame, len);
    bad_cs[len - 2] = (bad_cs[len - 2] == '0') ? '1' : '0';
    if (fix_parse_frame(bad_cs, len, &msg) != FIX_ERR_CHECKSUM) return false;

    // 3. Corrupted BodyLength (tamper inside body and recompute checksum -> BodyLength mismatch)
    uint8_t bad_bl[1024];
    memcpy(bad_bl, frame, len);
    bad_bl[10] = (bad_bl[10] == '9') ? '8' : '9'; // alters BodyLength digit
    uint32_t sum = 0;
    for (size_t i = 0; i < len - 7; i++) sum += bad_bl[i];
    sum &= 0xFFu;
    bad_bl[len - 4] = (uint8_t)('0' + (sum / 100u));
    bad_bl[len - 3] = (uint8_t)('0' + ((sum / 10u) % 10u));
    bad_bl[len - 2] = (uint8_t)('0' + (sum % 10u));
    if (fix_parse_frame(bad_bl, len, &msg) != FIX_ERR_BODY_LENGTH) return false;

    // 4. ExecutionReport with nested PartyIDs -> NoPartySubIDs
    size_t ex_len = fix_build_exec_report(frame, sizeof(frame), 202, 19);
    if (fix_parse_frame(frame, ex_len, &msg) != FIX_OK) return false;
    if (msg.msg_type != '8' || msg.num_parties != 3) return false;
    if (msg.parties[0].num_subs != 2 || msg.parties[2].num_subs != 2) return false;

    return true;
}

static uint64_t hash_parsed_msg(uint64_t h, const FixParsedMsg *m) {
    h = glorp_fnv1a64_u64(h, (uint64_t)m->msg_type);
    h = glorp_fnv1a64_u64(h, (uint64_t)m->seq_num);
    h = glorp_fnv1a64_u64(h, (uint64_t)m->body_length);
    h = glorp_fnv1a64_u64(h, (uint64_t)m->checksum);
    h = glorp_fnv1a64_u64(h, (uint64_t)m->symbol_hash);
    h = glorp_fnv1a64_u64(h, (uint64_t)m->price_fp);
    h = glorp_fnv1a64_u64(h, (uint64_t)m->qty_fp);
    h = glorp_fnv1a64_u64(h, (uint64_t)m->num_parties);
    for (uint32_t i = 0; i < m->num_parties; i++) {
        h = glorp_fnv1a64_u64(h, (uint64_t)m->parties[i].party_id_hash);
        h = glorp_fnv1a64_u64(h, (uint64_t)m->parties[i].party_role);
        h = glorp_fnv1a64_u64(h, (uint64_t)m->parties[i].num_subs);
    }
    h = glorp_fnv1a64_u64(h, (uint64_t)m->num_md_entries);
    for (uint32_t i = 0; i < m->num_md_entries; i++) {
        h = glorp_fnv1a64_u64(h, (uint64_t)m->md_entries[i].price_fp);
        h = glorp_fnv1a64_u64(h, (uint64_t)m->md_entries[i].size_fp);
    }
    return h;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    if (!verify_fix_kat()) return 0xDEAD0001ULL;

    uint8_t *stream_buf = (uint8_t *)glorp_malloc(FIX_STREAM_CAP);
    uint8_t *wire_batch = (uint8_t *)glorp_malloc(65536);
    FixParsedMsg *parsed = (FixParsedMsg *)glorp_malloc(sizeof(FixParsedMsg) * 160);
    if (!stream_buf || !wire_batch || !parsed) return 0xDEAD0002ULL;

    // Generate 160 mixed FIX 4.4 messages into a contiguous wire stream, injecting 4 corrupted frames
    size_t wire_len = 0;
    uint64_t rng = 0x202612180501ULL;
    for (uint32_t seq = 1; seq <= 160; seq++) {
        rng = rng * 6364136223846793005ULL + 1442695040888963407ULL;
        size_t flen = 0;
        uint32_t kind = seq & 3u;
        if (kind == 0) flen = fix_build_new_order(wire_batch + wire_len, 65536 - wire_len, seq, rng);
        else if (kind == 1) flen = fix_build_exec_report(wire_batch + wire_len, 65536 - wire_len, seq, rng);
        else if (kind == 2) flen = fix_build_md_snapshot(wire_batch + wire_len, 65536 - wire_len, seq, rng);
        else flen = fix_build_trade_capture(wire_batch + wire_len, 65536 - wire_len, seq, rng);

        if ((seq % 40u) == 0 && flen > 10) {
            // Corrupt checksum of every 40th frame to exercise error recovery
            wire_batch[wire_len + flen - 2] = (wire_batch[wire_len + flen - 2] == '9') ? '0' : '9';
        }
        wire_len += flen;
    }

    // Feed wire_batch in irregular TCP fragment sizes (13..59 bytes) to stress stream reassembly
    FixStream fs = { stream_buf, 0, FIX_STREAM_CAP };
    size_t pos = 0;
    size_t ok_cnt = 0;
    size_t err_cnt = 0;
    uint32_t step_idx = 0;
    while (pos < wire_len) {
        size_t chunk = 13u + ((step_idx * 17u) % 47u);
        if (pos + chunk > wire_len) chunk = wire_len - pos;
        fix_stream_feed(&fs, wire_batch + pos, chunk, parsed, 160, &ok_cnt, &err_cnt);
        pos += chunk;
        step_idx++;
    }

    if (ok_cnt != 156 || err_cnt != 4 || fs.len != 0) {
        return 0xDEAD0003ULL;
    }

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, (uint64_t)ok_cnt);
    h = glorp_fnv1a64_u64(h, (uint64_t)err_cnt);
    for (size_t i = 0; i < ok_cnt; i++) {
        h = hash_parsed_msg(h, &parsed[i]);
    }
    return h;
}
