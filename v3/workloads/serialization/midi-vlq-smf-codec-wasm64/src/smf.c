#include "smf.h"
#include "glorp_shim.h"
#include <string.h>

static uint8_t channel_data_bytes(uint8_t status) {
    uint8_t hi = status & 0xF0u;
    if (hi == 0xC0u || hi == 0xD0u) return 1u; /* Program Change, Channel Pressure */
    return 2u;
}

size_t smf_vlq_size(uint32_t v) {
    if (v < (1u << 7)) return 1;
    if (v < (1u << 14)) return 2;
    if (v < (1u << 21)) return 3;
    return 4;
}

bool smf_write_vlq(uint32_t v, uint8_t *out, size_t cap, size_t *pos) {
    if (v > 0x0FFFFFFFu) return false;
    uint8_t tmp[4];
    size_t n = 0;
    tmp[n++] = (uint8_t)(v & 0x7Fu);
    while (v >= 0x80u) {
        v >>= 7;
        tmp[n++] = (uint8_t)((v & 0x7Fu) | 0x80u);
    }
    if (*pos + n > cap) return false;
    for (size_t i = n; i > 0; i--) {
        out[(*pos)++] = tmp[i - 1];
    }
    return true;
}

bool smf_read_vlq(const uint8_t *in, size_t len, size_t *pos, uint32_t *out_val) {
    uint32_t val = 0;
    for (int i = 0; i < 4; i++) {
        if (*pos >= len) return false;
        uint8_t b = in[(*pos)++];
        /* Reject non-canonical leading 0x80 byte */
        if (i == 0 && b == 0x80u) return false;
        val = (val << 7) | (uint32_t)(b & 0x7Fu);
        if ((b & 0x80u) == 0u) {
            *out_val = val;
            return true;
        }
    }
    return false;
}

void smf_file_init(SmfFile *f, uint16_t format, uint16_t division, size_t track_count) {
    f->format = format;
    f->division = division;
    f->track_count = track_count;
    f->tracks = (SmfTrack *)glorp_calloc(track_count ? track_count : 1, sizeof(SmfTrack));
}

static SmfEvent *track_alloc_event(SmfTrack *t) {
    if (t->event_count == t->event_cap) {
        size_t ncap = t->event_cap == 0 ? 32 : t->event_cap * 2;
        SmfEvent *ne = (SmfEvent *)glorp_realloc(t->events, ncap * sizeof(SmfEvent));
        if (!ne) return NULL;
        t->events = ne;
        t->event_cap = ncap;
    }
    SmfEvent *ev = &t->events[t->event_count++];
    memset(ev, 0, sizeof(*ev));
    return ev;
}

bool smf_track_push_channel(SmfTrack *t, uint32_t delta, uint8_t status, uint8_t d1, uint8_t d2) {
    if (status < 0x80u || status >= 0xF0u) return false;
    SmfEvent *ev = track_alloc_event(t);
    if (!ev) return false;
    ev->delta_time = delta;
    ev->kind = SMF_EV_CHANNEL;
    ev->status = status;
    ev->data1 = d1 & 0x7Fu;
    ev->data2 = d2 & 0x7Fu;
    return true;
}

bool smf_track_push_meta(SmfTrack *t, uint32_t delta, uint8_t meta_type, const uint8_t *data, uint32_t len) {
    SmfEvent *ev = track_alloc_event(t);
    if (!ev) return false;
    ev->delta_time = delta;
    ev->kind = SMF_EV_META;
    ev->status = 0xFFu;
    ev->data1 = meta_type & 0x7Fu;
    ev->payload_len = len;
    if (len > 0) {
        ev->payload = (uint8_t *)glorp_malloc(len);
        if (!ev->payload) return false;
        memcpy(ev->payload, data, len);
    }
    return true;
}

bool smf_track_push_sysex(SmfTrack *t, uint32_t delta, uint8_t lead_byte, const uint8_t *data, uint32_t len) {
    if (lead_byte != 0xF0u && lead_byte != 0xF7u) return false;
    SmfEvent *ev = track_alloc_event(t);
    if (!ev) return false;
    ev->delta_time = delta;
    ev->kind = SMF_EV_SYSEX;
    ev->status = lead_byte;
    ev->payload_len = len;
    if (len > 0) {
        ev->payload = (uint8_t *)glorp_malloc(len);
        if (!ev->payload) return false;
        memcpy(ev->payload, data, len);
    }
    return true;
}

static bool write_u16_be(uint16_t v, uint8_t *out, size_t cap, size_t *pos) {
    if (*pos + 2 > cap) return false;
    out[(*pos)++] = (uint8_t)(v >> 8);
    out[(*pos)++] = (uint8_t)(v & 0xFFu);
    return true;
}

static bool write_u32_be(uint32_t v, uint8_t *out, size_t cap, size_t *pos) {
    if (*pos + 4 > cap) return false;
    out[(*pos)++] = (uint8_t)(v >> 24);
    out[(*pos)++] = (uint8_t)((v >> 16) & 0xFFu);
    out[(*pos)++] = (uint8_t)((v >> 8) & 0xFFu);
    out[(*pos)++] = (uint8_t)(v & 0xFFu);
    return true;
}

static uint16_t read_u16_be(const uint8_t *in, size_t *pos) {
    uint16_t v = ((uint16_t)in[*pos] << 8) | (uint16_t)in[*pos + 1];
    *pos += 2;
    return v;
}

static uint32_t read_u32_be(const uint8_t *in, size_t *pos) {
    uint32_t v = ((uint32_t)in[*pos] << 24) | ((uint32_t)in[*pos + 1] << 16) |
                 ((uint32_t)in[*pos + 2] << 8) | (uint32_t)in[*pos + 3];
    *pos += 4;
    return v;
}

bool smf_encode(const SmfFile *f, bool use_running_status, uint8_t *out, size_t cap, size_t *out_len) {
    size_t pos = 0;
    if (pos + 14 > cap) return false;

    /* MThd chunk */
    out[pos++] = 'M'; out[pos++] = 'T'; out[pos++] = 'h'; out[pos++] = 'd';
    if (!write_u32_be(6u, out, cap, &pos)) return false;
    if (!write_u16_be(f->format, out, cap, &pos)) return false;
    if (!write_u16_be((uint16_t)f->track_count, out, cap, &pos)) return false;
    if (!write_u16_be(f->division, out, cap, &pos)) return false;

    for (size_t ti = 0; ti < f->track_count; ti++) {
        const SmfTrack *trk = &f->tracks[ti];
        if (pos + 8 > cap) return false;
        out[pos++] = 'M'; out[pos++] = 'T'; out[pos++] = 'r'; out[pos++] = 'k';
        size_t len_patch = pos;
        pos += 4;
        size_t body_start = pos;

        uint8_t running_status = 0;
        bool saw_eot = false;

        for (size_t ei = 0; ei < trk->event_count; ei++) {
            const SmfEvent *ev = &trk->events[ei];
            if (!smf_write_vlq(ev->delta_time, out, cap, &pos)) return false;

            if (ev->kind == SMF_EV_CHANNEL) {
                if (!use_running_status || ev->status != running_status) {
                    if (pos >= cap) return false;
                    out[pos++] = ev->status;
                    running_status = ev->status;
                }
                uint8_t nbytes = channel_data_bytes(ev->status);
                if (pos + nbytes > cap) return false;
                out[pos++] = ev->data1 & 0x7Fu;
                if (nbytes == 2u) {
                    out[pos++] = ev->data2 & 0x7Fu;
                }
            } else if (ev->kind == SMF_EV_META) {
                /* Meta event cancels running status per SMF 1.0 spec */
                running_status = 0;
                if (pos + 2 > cap) return false;
                out[pos++] = 0xFFu;
                out[pos++] = ev->data1 & 0x7Fu;
                if (!smf_write_vlq(ev->payload_len, out, cap, &pos)) return false;
                if (pos + ev->payload_len > cap) return false;
                if (ev->payload_len > 0) {
                    memcpy(out + pos, ev->payload, ev->payload_len);
                    pos += ev->payload_len;
                }
                if (ev->data1 == 0x2Fu && ev->payload_len == 0) {
                    saw_eot = true;
                }
            } else { /* SMF_EV_SYSEX */
                /* SysEx cancels running status per SMF 1.0 spec */
                running_status = 0;
                if (pos >= cap) return false;
                out[pos++] = ev->status;
                if (!smf_write_vlq(ev->payload_len, out, cap, &pos)) return false;
                if (pos + ev->payload_len > cap) return false;
                if (ev->payload_len > 0) {
                    memcpy(out + pos, ev->payload, ev->payload_len);
                    pos += ev->payload_len;
                }
            }
        }

        if (!saw_eot) {
            /* Automatically append mandatory End-Of-Track meta event (00 FF 2F 00) */
            if (pos + 4 > cap) return false;
            out[pos++] = 0x00u;
            out[pos++] = 0xFFu;
            out[pos++] = 0x2Fu;
            out[pos++] = 0x00u;
        }

        uint32_t trk_len = (uint32_t)(pos - body_start);
        size_t tmp_pos = len_patch;
        write_u32_be(trk_len, out, cap, &tmp_pos);
    }

    *out_len = pos;
    return true;
}

bool smf_decode(const uint8_t *in, size_t len, SmfFile *out_file) {
    size_t pos = 0;
    if (len < 14) return false;
    if (memcmp(in, "MThd", 4) != 0) return false;
    pos += 4;
    uint32_t hdr_len = read_u32_be(in, &pos);
    if (hdr_len < 6 || pos + hdr_len > len) return false;

    uint16_t format = read_u16_be(in, &pos);
    uint16_t ntrks = read_u16_be(in, &pos);
    uint16_t division = read_u16_be(in, &pos);
    if (hdr_len > 6) pos += (hdr_len - 6);

    smf_file_init(out_file, format, division, ntrks);
    if (!out_file->tracks) return false;

    for (size_t ti = 0; ti < ntrks; ti++) {
        if (pos + 8 > len) return false;
        if (memcmp(in + pos, "MTrk", 4) != 0) return false;
        pos += 4;
        uint32_t trk_len = read_u32_be(in, &pos);
        if (pos + trk_len > len) return false;

        size_t trk_end = pos + trk_len;
        SmfTrack *trk = &out_file->tracks[ti];
        trk->chunk_checksum = glorp_fnv1a64_bytes(glorp_fnv1a64_init(), in + pos, trk_len);

        uint8_t running_status = 0;
        while (pos < trk_end) {
            uint32_t delta = 0;
            if (!smf_read_vlq(in, trk_end, &pos, &delta)) return false;
            if (pos >= trk_end) return false;

            uint8_t b = in[pos];
            if (b == 0xFFu) {
                pos++;
                running_status = 0;
                if (pos >= trk_end) return false;
                uint8_t meta_type = in[pos++];
                uint32_t mlen = 0;
                if (!smf_read_vlq(in, trk_end, &pos, &mlen)) return false;
                if (pos + mlen > trk_end) return false;
                if (!smf_track_push_meta(trk, delta, meta_type, in + pos, mlen)) return false;
                pos += mlen;
            } else if (b == 0xF0u || b == 0xF7u) {
                pos++;
                running_status = 0;
                uint32_t slen = 0;
                if (!smf_read_vlq(in, trk_end, &pos, &slen)) return false;
                if (pos + slen > trk_end) return false;
                if (!smf_track_push_sysex(trk, delta, b, in + pos, slen)) return false;
                pos += slen;
            } else {
                uint8_t status;
                if ((b & 0x80u) != 0u) {
                    if (b >= 0xF0u) return false;
                    status = b;
                    pos++;
                    running_status = status;
                } else {
                    if (running_status == 0u) return false;
                    status = running_status;
                }
                uint8_t nbytes = channel_data_bytes(status);
                if (pos + nbytes > trk_end) return false;
                uint8_t d1 = in[pos++];
                uint8_t d2 = (nbytes == 2u) ? in[pos++] : 0u;
                if ((d1 & 0x80u) != 0u || (d2 & 0x80u) != 0u) return false;
                if (!smf_track_push_channel(trk, delta, status, d1, d2)) return false;
            }
        }
        if (pos != trk_end) return false;
    }

    return true;
}

bool smf_files_equal(const SmfFile *a, const SmfFile *b) {
    if (a->format != b->format || a->division != b->division || a->track_count != b->track_count) {
        return false;
    }
    for (size_t ti = 0; ti < a->track_count; ti++) {
        const SmfTrack *ta = &a->tracks[ti];
        const SmfTrack *tb = &b->tracks[ti];
        if (ta->event_count != tb->event_count) return false;
        for (size_t ei = 0; ei < ta->event_count; ei++) {
            const SmfEvent *ea = &ta->events[ei];
            const SmfEvent *eb = &tb->events[ei];
            if (ea->delta_time != eb->delta_time || ea->kind != eb->kind ||
                ea->status != eb->status || ea->data1 != eb->data1 ||
                ea->data2 != eb->data2 || ea->payload_len != eb->payload_len) {
                return false;
            }
            if (ea->payload_len > 0 && memcmp(ea->payload, eb->payload, ea->payload_len) != 0) {
                return false;
            }
        }
    }
    return true;
}

uint64_t smf_hash_file(uint64_t h, const SmfFile *f) {
    h = glorp_fnv1a64_u64(h, ((uint64_t)f->format << 32) | (uint64_t)f->division);
    for (size_t ti = 0; ti < f->track_count; ti++) {
        const SmfTrack *t = &f->tracks[ti];
        h = glorp_fnv1a64_u64(h, t->chunk_checksum);
        h = glorp_fnv1a64_u64(h, (uint64_t)t->event_count);
        for (size_t ei = 0; ei < t->event_count; ei++) {
            const SmfEvent *ev = &t->events[ei];
            uint64_t packed = ((uint64_t)ev->delta_time << 24) | ((uint64_t)ev->status << 16) |
                              ((uint64_t)ev->data1 << 8) | (uint64_t)ev->data2;
            h = glorp_fnv1a64_u64(h, packed);
            if (ev->payload_len > 0) {
                h = glorp_fnv1a64_bytes(h, ev->payload, ev->payload_len);
            }
        }
    }
    return h;
}
