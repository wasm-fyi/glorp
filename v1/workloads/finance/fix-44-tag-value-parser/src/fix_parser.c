#include "fix44.h"

static bool parse_u32_span(const uint8_t *p, size_t len, uint32_t *out) {
    if (len == 0 || len > 10) return false;
    uint64_t v = 0;
    for (size_t i = 0; i < len; i++) {
        uint8_t c = p[i];
        if (c < '0' || c > '9') return false;
        v = v * 10u + (uint64_t)(c - '0');
        if (v > 0xFFFFFFFFULL) return false;
    }
    *out = (uint32_t)v;
    return true;
}

static bool parse_fixed_decimal(const uint8_t *p, size_t len, uint32_t frac_digits, int64_t *out) {
    if (len == 0) return false;
    size_t i = 0;
    int64_t sign = 1;
    if (p[i] == '-') { sign = -1; i++; }
    else if (p[i] == '+') { i++; }
    if (i >= len) return false;

    int64_t whole = 0;
    bool seen_digit = false;
    while (i < len && p[i] != '.') {
        uint8_t c = p[i];
        if (c < '0' || c > '9') return false;
        whole = whole * 10 + (int64_t)(c - '0');
        seen_digit = true;
        i++;
    }
    int64_t frac = 0;
    uint32_t f_cnt = 0;
    if (i < len && p[i] == '.') {
        i++;
        while (i < len) {
            uint8_t c = p[i];
            if (c < '0' || c > '9') return false;
            seen_digit = true;
            if (f_cnt < frac_digits) {
                frac = frac * 10 + (int64_t)(c - '0');
                f_cnt++;
            }
            i++;
        }
    }
    if (!seen_digit) return false;
    while (f_cnt < frac_digits) {
        frac *= 10;
        f_cnt++;
    }
    int64_t scale = 1;
    for (uint32_t k = 0; k < frac_digits; k++) scale *= 10;
    *out = sign * (whole * scale + frac);
    return true;
}

static uint32_t fnv32_span(const uint8_t *p, size_t len) {
    uint32_t h = 2166136261u;
    for (size_t i = 0; i < len; i++) {
        h ^= p[i];
        h *= 16777619u;
    }
    return h;
}

static bool match_lit(const uint8_t *p, size_t len, const char *lit, size_t lit_len) {
    if (len != lit_len) return false;
    for (size_t i = 0; i < len; i++) {
        if (p[i] != (uint8_t)lit[i]) return false;
    }
    return true;
}

static const FixTagField *find_tag(const FixParsedMsg *m, uint32_t tag) {
    for (uint32_t i = 0; i < m->num_tags; i++) {
        if (m->tags[i].tag == tag) return &m->tags[i];
    }
    return NULL;
}

static FixStatus parse_party_group(const uint8_t *frame, const FixParsedMsg *m, uint32_t *io_idx, FixParsedMsg *out) {
    const FixTagField *cnt_f = &m->tags[*io_idx];
    uint32_t declared = 0;
    if (!parse_u32_span(frame + cnt_f->val_off, cnt_f->val_len, &declared)) {
        return FIX_ERR_GROUP_COUNT;
    }
    if (declared > FIX_MAX_PARTIES) return FIX_ERR_GROUP_COUNT;

    uint32_t idx = *io_idx + 1;
    uint32_t count = 0;
    FixPartyEntry *cur = NULL;
    bool in_sub = false;
    uint32_t sub_declared = 0;
    uint32_t sub_seen = 0;

    while (idx < m->num_tags) {
        const FixTagField *f = &m->tags[idx];
        uint32_t t = f->tag;
        const uint8_t *vp = frame + f->val_off;
        size_t vl = f->val_len;

        if (t == 448) { // PartyID starts a new Party group item
            if (in_sub && sub_seen != sub_declared) return FIX_ERR_GROUP_COUNT;
            in_sub = false;
            if (count >= declared) break;
            cur = &out->parties[count++];
            memset(cur, 0, sizeof(*cur));
            cur->party_id_hash = fnv32_span(vp, vl);
            idx++;
        } else if (t == 447 && cur != NULL) {
            cur->party_id_source = (vl > 0) ? vp[0] : 0;
            idx++;
        } else if (t == 452 && cur != NULL) {
            uint32_t role = 0;
            if (!parse_u32_span(vp, vl, &role)) return FIX_ERR_SYNTAX;
            cur->party_role = role;
            idx++;
        } else if (t == 802 && cur != NULL) { // Nested NoPartySubIDs
            if (!parse_u32_span(vp, vl, &sub_declared) || sub_declared > FIX_MAX_PARTY_SUBS) {
                return FIX_ERR_GROUP_COUNT;
            }
            in_sub = true;
            sub_seen = 0;
            idx++;
        } else if (t == 523 && cur != NULL && in_sub) { // PartySubID starts sub-item
            if (sub_seen >= sub_declared) {
                in_sub = false;
                continue;
            }
            cur->sub_id_hash[sub_seen] = fnv32_span(vp, vl);
            cur->num_subs = ++sub_seen;
            idx++;
        } else if (t == 803 && cur != NULL && in_sub && sub_seen > 0) {
            uint32_t st = 0;
            if (!parse_u32_span(vp, vl, &st)) return FIX_ERR_SYNTAX;
            cur->sub_type[sub_seen - 1] = st;
            idx++;
        } else {
            break;
        }
    }
    if (in_sub && sub_seen != sub_declared) return FIX_ERR_GROUP_COUNT;
    if (count != declared) return FIX_ERR_GROUP_COUNT;
    out->num_parties = count;
    *io_idx = idx;
    return FIX_OK;
}

static FixStatus parse_md_group(const uint8_t *frame, const FixParsedMsg *m, uint32_t *io_idx, FixParsedMsg *out) {
    const FixTagField *cnt_f = &m->tags[*io_idx];
    uint32_t declared = 0;
    if (!parse_u32_span(frame + cnt_f->val_off, cnt_f->val_len, &declared)) {
        return FIX_ERR_GROUP_COUNT;
    }
    if (declared > FIX_MAX_MD_ENTRIES) return FIX_ERR_GROUP_COUNT;

    uint32_t idx = *io_idx + 1;
    uint32_t count = 0;
    FixMdEntry *cur = NULL;
    // In MarketDataIncrementalRefresh ('X'), delimiter is 279=MDUpdateAction; in 'W', delimiter is 269=MDEntryType
    uint32_t delim_tag = (m->msg_type == 'X') ? 279u : 269u;

    while (idx < m->num_tags) {
        const FixTagField *f = &m->tags[idx];
        uint32_t t = f->tag;
        const uint8_t *vp = frame + f->val_off;
        size_t vl = f->val_len;

        if (t == delim_tag) {
            if (count >= declared) break;
            cur = &out->md_entries[count++];
            memset(cur, 0, sizeof(*cur));
            if (t == 279) cur->update_action = (vl > 0) ? vp[0] : 0;
            else cur->entry_type = (vl > 0) ? vp[0] : 0;
            idx++;
        } else if (cur != NULL && (t == 269 || t == 270 || t == 271 || t == 272 || t == 273 || t == 276 || t == 290)) {
            if (t == 269) cur->entry_type = (vl > 0) ? vp[0] : 0;
            else if (t == 270) {
                if (!parse_fixed_decimal(vp, vl, 6, &cur->price_fp)) return FIX_ERR_SYNTAX;
            } else if (t == 271) {
                if (!parse_fixed_decimal(vp, vl, 4, &cur->size_fp)) return FIX_ERR_SYNTAX;
            } else if (t == 290) {
                if (!parse_u32_span(vp, vl, &cur->entry_pos_no)) return FIX_ERR_SYNTAX;
            }
            idx++;
        } else {
            break;
        }
    }
    if (count != declared) return FIX_ERR_GROUP_COUNT;
    out->num_md_entries = count;
    *io_idx = idx;
    return FIX_OK;
}

FixStatus fix_parse_frame(const uint8_t *frame, size_t len, FixParsedMsg *out) {
    memset(out, 0, sizeof(*out));
    if (len < 20) return FIX_ERR_SYNTAX;

    // 1. Scan SOH-delimited tag=value pairs
    size_t pos = 0;
    while (pos < len) {
        size_t eq = pos;
        while (eq < len && frame[eq] != '=' && frame[eq] != FIX_SOH) eq++;
        if (eq >= len || frame[eq] != '=' || eq == pos) return FIX_ERR_SYNTAX;

        uint32_t tag = 0;
        if (!parse_u32_span(frame + pos, eq - pos, &tag)) return FIX_ERR_SYNTAX;

        size_t vstart = eq + 1;
        size_t soh = vstart;
        while (soh < len && frame[soh] != FIX_SOH) soh++;
        if (soh >= len) return FIX_ERR_SYNTAX;

        if (out->num_tags >= FIX_MAX_TAGS) return FIX_ERR_SYNTAX;
        FixTagField *tf = &out->tags[out->num_tags++];
        tf->tag = tag;
        tf->val_off = (uint16_t)vstart;
        tf->val_len = (uint16_t)(soh - vstart);
        pos = soh + 1;
    }

    if (out->num_tags < 4) return FIX_ERR_MISSING_TAG;

    // 2. Tag 8 (BeginString) MUST be first and equal "FIX.4.4"
    if (out->tags[0].tag != 8 || !match_lit(frame + out->tags[0].val_off, out->tags[0].val_len, "FIX.4.4", 7)) {
        return FIX_ERR_BEGIN_STRING;
    }

    // 3. Tag 9 (BodyLength) MUST be second
    if (out->tags[1].tag != 9) return FIX_ERR_BODY_LENGTH;
    uint32_t body_len = 0;
    if (!parse_u32_span(frame + out->tags[1].val_off, out->tags[1].val_len, &body_len)) {
        return FIX_ERR_BODY_LENGTH;
    }
    out->body_length = body_len;

    // 4. Tag 10 (CheckSum) MUST be last, 3 digits
    const FixTagField *cs_field = &out->tags[out->num_tags - 1];
    if (cs_field->tag != 10 || cs_field->val_len != 3) return FIX_ERR_CHECKSUM;
    uint32_t expected_cs = 0;
    if (!parse_u32_span(frame + cs_field->val_off, 3, &expected_cs) || expected_cs > 255) {
        return FIX_ERR_CHECKSUM;
    }

    // Body starts immediately after "9=<len>\x01" and ends immediately before "10=xxx\x01"
    size_t body_start = (size_t)out->tags[1].val_off + (size_t)out->tags[1].val_len + 1;
    size_t cs_tag_start = (size_t)out->tags[out->num_tags - 2].val_off + (size_t)out->tags[out->num_tags - 2].val_len + 1;
    if (cs_tag_start < body_start || (cs_tag_start - body_start) != (size_t)body_len) {
        return FIX_ERR_BODY_LENGTH;
    }

    // Verify CheckSum = sum(frame[0 .. cs_tag_start)) mod 256
    uint32_t sum = 0;
    for (size_t i = 0; i < cs_tag_start; i++) sum += frame[i];
    sum &= 0xFFu;
    if (sum != expected_cs) return FIX_ERR_CHECKSUM;
    out->checksum = (uint8_t)sum;

    // 5. Tag 35 (MsgType) MUST be third
    if (out->tags[2].tag != 35 || out->tags[2].val_len == 0) return FIX_ERR_MISSING_TAG;
    out->msg_type = frame[out->tags[2].val_off];

    const FixTagField *seq_f = find_tag(out, 34);
    if (!seq_f || !parse_u32_span(frame + seq_f->val_off, seq_f->val_len, &out->seq_num)) {
        return FIX_ERR_MISSING_TAG;
    }

    // 6. Extract common scalar fields & repeating groups
    for (uint32_t idx = 3; idx < out->num_tags - 1; ) {
        uint32_t t = out->tags[idx].tag;
        const uint8_t *vp = frame + out->tags[idx].val_off;
        size_t vl = out->tags[idx].val_len;

        if (t == 453) {
            FixStatus st = parse_party_group(frame, out, &idx, out);
            if (st != FIX_OK) return st;
            continue;
        }
        if (t == 268) {
            FixStatus st = parse_md_group(frame, out, &idx, out);
            if (st != FIX_OK) return st;
            continue;
        }
        if (t == 55) out->symbol_hash = fnv32_span(vp, vl);
        else if (t == 54) out->side = (vl > 0) ? vp[0] : 0;
        else if (t == 44 || t == 31 || t == 6) {
            if (!parse_fixed_decimal(vp, vl, 6, &out->price_fp)) return FIX_ERR_SYNTAX;
        } else if (t == 38 || t == 32) {
            if (!parse_fixed_decimal(vp, vl, 4, &out->qty_fp)) return FIX_ERR_SYNTAX;
        } else if (t == 14) {
            if (!parse_fixed_decimal(vp, vl, 4, &out->cum_qty_fp)) return FIX_ERR_SYNTAX;
        }
        idx++;
    }

    return FIX_OK;
}

static ptrdiff_t find_frame_end(const uint8_t *buf, size_t len) {
    // Look for "\x0110=DDD\x01"
    for (size_t i = 0; i + 7 < len; i++) {
        if (buf[i] == FIX_SOH && buf[i + 1] == '1' && buf[i + 2] == '0' && buf[i + 3] == '=') {
            if (buf[i + 4] >= '0' && buf[i + 4] <= '9' &&
                buf[i + 5] >= '0' && buf[i + 5] <= '9' &&
                buf[i + 6] >= '0' && buf[i + 6] <= '9' &&
                buf[i + 7] == FIX_SOH) {
                return (ptrdiff_t)(i + 8);
            }
        }
    }
    return -1;
}

FixStatus fix_stream_feed(FixStream *s, const uint8_t *chunk, size_t chunk_len,
                          FixParsedMsg *out_msgs, size_t max_msgs,
                          size_t *out_ok, size_t *out_err) {
    if (s->len + chunk_len > s->cap) {
        s->len = 0; // resync on overflow
    }
    memcpy(s->buf + s->len, chunk, chunk_len);
    s->len += chunk_len;

    while (s->len >= 12) {
        // Sync to "8=FIX.4.4\x01" if garbage prefix present
        size_t sync = 0;
        while (sync + 1 < s->len && !(s->buf[sync] == '8' && s->buf[sync + 1] == '=')) {
            sync++;
        }
        if (sync > 0) {
            memmove(s->buf, s->buf + sync, s->len - sync);
            s->len -= sync;
        }
        ptrdiff_t end_off = find_frame_end(s->buf, s->len);
        if (end_off < 0) break;

        size_t frame_len = (size_t)end_off;
        FixParsedMsg tmp;
        FixStatus st = fix_parse_frame(s->buf, frame_len, &tmp);
        if (st == FIX_OK) {
            if (*out_ok < max_msgs) {
                out_msgs[*out_ok] = tmp;
            }
            (*out_ok)++;
        } else {
            (*out_err)++;
        }

        if (frame_len < s->len) {
            memmove(s->buf, s->buf + frame_len, s->len - frame_len);
        }
        s->len -= frame_len;
    }

    return FIX_OK;
}
