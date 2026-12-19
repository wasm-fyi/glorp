#ifndef RFC9218_H
#define RFC9218_H

#include <stdint.h>
#include <stddef.h>

#define RFC9218_URGENCIES 8u
#define RFC9218_DEFAULT_U 3u
#define RFC9218_MAX_STREAMS 128u

typedef struct {
    uint8_t urgency;     /* 0 (highest) .. 7 (lowest), default 3 */
    uint8_t incremental; /* 0 = sequential FIFO, 1 = incremental RR */
} Rfc9218Priority;

typedef struct {
    uint32_t stream_id;
    int32_t  remaining_bytes;
    int32_t  deficit;
    uint32_t weight;
    uint32_t frames_sent;
    uint32_t finish_tick;
    Rfc9218Priority prio;
    int32_t  next; /* intrusive index in bucket queue, -1 = end */
} HttpStream;

typedef struct {
    int32_t head;
    int32_t tail;
    uint32_t count;
} BucketQueue;

typedef struct {
    HttpStream  streams[RFC9218_MAX_STREAMS];
    uint32_t    stream_count;
    BucketQueue non_inc[RFC9218_URGENCIES];
    BucketQueue inc[RFC9218_URGENCIES];
    uint32_t    active_mask; /* bit u set iff non_inc[u].count + inc[u].count > 0 */
    uint32_t    tick;
} Rfc9218Scheduler;

int32_t rfc9218_pick_bucket_hint(uint32_t active_mask, uint32_t out_quantum_ptr);

void rfc9218_parse_sf_priority(const char *val, size_t len, Rfc9218Priority *out);
void rfc9218_scheduler_init(Rfc9218Scheduler *sched);
int32_t rfc9218_add_request(Rfc9218Scheduler *sched, uint32_t stream_id, const char *raw_req, size_t req_len, int32_t body_bytes, uint32_t weight);
int rfc9218_apply_priority_update(Rfc9218Scheduler *sched, const uint8_t *frame, size_t frame_len);
uint64_t rfc9218_step_schedule(Rfc9218Scheduler *sched, uint32_t max_steps);

#endif
