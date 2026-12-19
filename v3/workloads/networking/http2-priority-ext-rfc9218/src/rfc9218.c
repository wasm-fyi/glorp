#include "rfc9218.h"
#include "picohttpparser.h"
#include <string.h>

static void queue_push(BucketQueue *q, HttpStream *streams, int32_t idx) {
    streams[idx].next = -1;
    if (q->tail < 0) {
        q->head = idx;
        q->tail = idx;
    } else {
        streams[q->tail].next = idx;
        q->tail = idx;
    }
    q->count++;
}

static int32_t queue_pop(BucketQueue *q, HttpStream *streams) {
    int32_t idx = q->head;
    if (idx < 0) return -1;
    q->head = streams[idx].next;
    if (q->head < 0) q->tail = -1;
    streams[idx].next = -1;
    q->count--;
    return idx;
}

static int queue_remove(BucketQueue *q, HttpStream *streams, int32_t target) {
    int32_t prev = -1;
    int32_t cur = q->head;
    while (cur >= 0) {
        if (cur == target) {
            if (prev < 0) q->head = streams[cur].next;
            else streams[prev].next = streams[cur].next;
            if (q->tail == cur) q->tail = prev;
            streams[cur].next = -1;
            q->count--;
            return 1;
        }
        prev = cur;
        cur = streams[cur].next;
    }
    return 0;
}

static inline void refresh_mask(Rfc9218Scheduler *sched, uint8_t u) {
    if (sched->non_inc[u].count + sched->inc[u].count > 0) {
        sched->active_mask |= (1u << u);
    } else {
        sched->active_mask &= ~(1u << u);
    }
}

/* RFC 8941 Structured Field dictionary parser for RFC 9218 Priority (`u=0..7, i, i=?0/1`). */
void rfc9218_parse_sf_priority(const char *val, size_t len, Rfc9218Priority *out) {
    out->urgency = RFC9218_DEFAULT_U;
    out->incremental = 0;
    if (!val || len == 0) return;

    size_t i = 0;
    while (i < len) {
        while (i < len && (val[i] == ' ' || val[i] == '\t' || val[i] == ',')) i++;
        if (i >= len) break;

        size_t kstart = i;
        while (i < len && val[i] != '=' && val[i] != ',' && val[i] != ';' && val[i] != ' ') i++;
        size_t klen = i - kstart;

        int has_eq = (i < len && val[i] == '=');
        size_t vstart = i, vlen = 0;
        if (has_eq) {
            i++;
            while (i < len && val[i] == ' ') i++;
            vstart = i;
            if (i < len && val[i] == '"') {
                i++;
                while (i < len && val[i] != '"') i++;
                if (i < len) i++;
            } else {
                while (i < len && val[i] != ',' && val[i] != ';') i++;
            }
            vlen = i - vstart;
            while (vlen > 0 && val[vstart + vlen - 1] == ' ') vlen--;
        }

        if (klen == 1 && val[kstart] == 'u' && has_eq && vlen == 1) {
            char c = val[vstart];
            if (c >= '0' && c <= '7') {
                out->urgency = (uint8_t)(c - '0');
            }
        } else if (klen == 1 && val[kstart] == 'i') {
            if (!has_eq) {
                out->incremental = 1;
            } else if (vlen == 2 && val[vstart] == '?') {
                if (val[vstart + 1] == '1') out->incremental = 1;
                else if (val[vstart + 1] == '0') out->incremental = 0;
            }
        }

        /* Skip optional SF parameters `;foo=bar` until `,` */
        while (i < len && val[i] != ',') i++;
        if (i < len && val[i] == ',') i++;
    }
}

void rfc9218_scheduler_init(Rfc9218Scheduler *sched) {
    memset(sched, 0, sizeof(*sched));
    for (uint32_t u = 0; u < RFC9218_URGENCIES; u++) {
        sched->non_inc[u].head = -1;
        sched->non_inc[u].tail = -1;
        sched->inc[u].head = -1;
        sched->inc[u].tail = -1;
    }
}

static int ascii_ieq(const char *a, size_t alen, const char *b) {
    size_t blen = strlen(b);
    if (alen != blen) return 0;
    for (size_t i = 0; i < alen; i++) {
        char ca = a[i];
        char cb = b[i];
        if (ca >= 'A' && ca <= 'Z') ca += 32;
        if (cb >= 'A' && cb <= 'Z') cb += 32;
        if (ca != cb) return 0;
    }
    return 1;
}

int32_t rfc9218_add_request(
    Rfc9218Scheduler *sched,
    uint32_t stream_id,
    const char *raw_req,
    size_t req_len,
    int32_t body_bytes,
    uint32_t weight
) {
    if (sched->stream_count >= RFC9218_MAX_STREAMS) return -1;

    const char *method = NULL, *path = NULL;
    size_t method_len = 0, path_len = 0;
    int minor_version = 0;
    struct phr_header headers[16];
    size_t num_headers = 16;

    int rc = phr_parse_request(
        raw_req, req_len, &method, &method_len, &path, &path_len,
        &minor_version, headers, &num_headers, 0
    );

    Rfc9218Priority prio = { RFC9218_DEFAULT_U, 0 };
    if (rc > 0) {
        for (size_t h = 0; h < num_headers; h++) {
            if (ascii_ieq(headers[h].name, headers[h].name_len, "priority")) {
                rfc9218_parse_sf_priority(headers[h].value, headers[h].value_len, &prio);
            }
        }
    }

    int32_t idx = (int32_t)sched->stream_count++;
    HttpStream *st = &sched->streams[idx];
    st->stream_id = stream_id;
    st->remaining_bytes = body_bytes;
    st->deficit = 0;
    st->weight = weight > 0 ? weight : 1;
    st->frames_sent = 0;
    st->finish_tick = 0;
    st->prio = prio;
    st->next = -1;

    BucketQueue *q = prio.incremental ? &sched->inc[prio.urgency] : &sched->non_inc[prio.urgency];
    queue_push(q, sched->streams, idx);
    refresh_mask(sched, prio.urgency);
    return idx;
}

/* RFC 9218 §7.1 HTTP/2 PRIORITY_UPDATE frame parser (type=0x10, 4B stream ID + ASCII SF) */
int rfc9218_apply_priority_update(Rfc9218Scheduler *sched, const uint8_t *frame, size_t frame_len) {
    if (frame_len < 13) return -1;
    uint32_t payload_len = ((uint32_t)frame[0] << 16) | ((uint32_t)frame[1] << 8) | frame[2];
    uint8_t ftype = frame[3];
    if (ftype != 0x10u || (size_t)(9 + payload_len) > frame_len || payload_len < 4) return -1;

    const uint8_t *pl = frame + 9;
    uint32_t target_sid = (((uint32_t)(pl[0] & 0x7Fu) << 24) |
                           ((uint32_t)pl[1] << 16) |
                           ((uint32_t)pl[2] << 8) |
                           pl[3]);

    Rfc9218Priority new_p;
    rfc9218_parse_sf_priority((const char *)(pl + 4), payload_len - 4, &new_p);

    for (uint32_t i = 0; i < sched->stream_count; i++) {
        HttpStream *st = &sched->streams[i];
        if (st->stream_id == target_sid && st->remaining_bytes > 0) {
            uint8_t old_u = st->prio.urgency;
            BucketQueue *old_q = st->prio.incremental ? &sched->inc[old_u] : &sched->non_inc[old_u];
            if (queue_remove(old_q, sched->streams, (int32_t)i)) {
                refresh_mask(sched, old_u);
                st->prio = new_p;
                BucketQueue *new_q = new_p.incremental ? &sched->inc[new_p.urgency] : &sched->non_inc[new_p.urgency];
                queue_push(new_q, sched->streams, (int32_t)i);
                refresh_mask(sched, new_p.urgency);
                return 1;
            }
        }
    }
    return 0;
}

uint64_t rfc9218_step_schedule(Rfc9218Scheduler *sched, uint32_t max_steps) {
    uint64_t trace_hash = 14695981039346656037ULL;
    uint32_t steps = 0;

    while (steps < max_steps && sched->active_mask != 0) {
        uint32_t quantum = 0;
        int32_t u = rfc9218_pick_bucket_hint(sched->active_mask, (uint32_t)(uintptr_t)&quantum);
        if (u < 0) break;

        /* Non-incremental streams take precedence within urgency bucket u (FIFO) */
        if (sched->non_inc[u].count > 0) {
            int32_t idx = queue_pop(&sched->non_inc[u], sched->streams);
            HttpStream *st = &sched->streams[idx];
            int32_t sent = st->remaining_bytes < (int32_t)quantum ? st->remaining_bytes : (int32_t)quantum;
            st->remaining_bytes -= sent;
            st->frames_sent++;
            sched->tick++;
            trace_hash ^= ((uint64_t)st->stream_id << 32) | ((uint64_t)sent << 8) | (uint64_t)u;
            trace_hash *= 1099511628211ULL;

            if (st->remaining_bytes > 0) {
                /* Re-insert at head to drain non-incremental stream before next peer */
                st->next = sched->non_inc[u].head;
                sched->non_inc[u].head = idx;
                if (sched->non_inc[u].tail < 0) sched->non_inc[u].tail = idx;
                sched->non_inc[u].count++;
            } else {
                st->finish_tick = sched->tick;
                refresh_mask(sched, (uint8_t)u);
            }
            steps++;
        } else if (sched->inc[u].count > 0) {
            /* Incremental streams share bandwidth via Weighted Deficit Round-Robin */
            int32_t idx = queue_pop(&sched->inc[u], sched->streams);
            HttpStream *st = &sched->streams[idx];
            st->deficit += (int32_t)(quantum * st->weight);
            int32_t chunk = st->remaining_bytes < st->deficit ? st->remaining_bytes : st->deficit;
            if (chunk > 0) {
                st->remaining_bytes -= chunk;
                st->deficit -= chunk;
                st->frames_sent++;
                sched->tick++;
                trace_hash ^= ((uint64_t)st->stream_id << 32) | ((uint64_t)chunk << 8) | ((uint64_t)u | 0x80u);
                trace_hash *= 1099511628211ULL;
            }
            if (st->remaining_bytes > 0) {
                queue_push(&sched->inc[u], sched->streams, idx);
            } else {
                st->finish_tick = sched->tick;
                refresh_mask(sched, (uint8_t)u);
            }
            steps++;
        }
    }
    return trace_hash;
}
