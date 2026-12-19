#ifndef MPQUIC_H
#define MPQUIC_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

#define MP_NUM_PATHS    4
#define MP_NUM_STREAMS  8
#define MP_MAX_INFLIGHT 256
#define MP_MAX_REORDER  64

typedef enum {
    PATH_ACTIVE   = 1,
    PATH_STANDBY  = 2,
    PATH_DEGRADED = 3,
    PATH_CLOSED   = 4
} path_state_t;

typedef struct {
    uint32_t     path_id;
    path_state_t state;
    float        srtt_us;
    float        rttvar_us;
    float        min_rtt_us;
    float        loss_ewma;
    float        bw_bps;
    uint32_t     cwnd_bytes;
    uint32_t     ssthresh_bytes;
    uint32_t     bytes_in_flight;
    int32_t      pacing_tokens;
    uint64_t     pn_next;
    uint64_t     delivered_bytes;
    uint64_t     retrans_bytes;
    uint32_t     pkt_sent;
    uint32_t     pkt_acked;
    uint32_t     pkt_lost;
} mp_path_t;

typedef struct {
    uint32_t stream_id;
    uint8_t  priority;     // 0 = highest (RPC control), 3 = lowest (bulk)
    uint32_t send_off;
    uint32_t acked_off;
    uint32_t queued_bytes;
    uint32_t rx_contig_off;
    uint32_t ooo_spans[MP_MAX_REORDER];
    uint32_t ooo_lens[MP_MAX_REORDER];
    uint32_t ooo_count;
    uint64_t hol_stall_us;
} mp_stream_t;

typedef struct {
    bool     used;
    bool     is_retrans;
    uint32_t path_id;
    uint64_t pn;
    uint32_t stream_id;
    uint32_t stream_off;
    uint32_t len;
    uint64_t sent_us;
    uint64_t arrive_us;
    bool     will_drop;
} mp_inflight_pkt_t;

typedef struct {
    int32_t best_path;
    int32_t backup_path;
    float   best_score_us;
} path_pick_t;

typedef struct {
    mp_path_t         paths[MP_NUM_PATHS];
    mp_stream_t       streams[MP_NUM_STREAMS];
    mp_inflight_pkt_t inflight[MP_MAX_INFLIGHT];
    uint32_t          rebal_moves;
    uint32_t          dup_sends;
    uint64_t          total_rx_bytes;
    uint64_t          digest;
} mp_conn_t;

void mp_path_init(mp_path_t *p, uint32_t id, float init_rtt_us, float bw_mbps, uint32_t init_cwnd);
void mp_rtt_sample(mp_path_t *p, float sample_us, float ack_delay_us);
void mp_on_ack(mp_path_t *p, uint32_t bytes, float sample_rtt_us);
void mp_on_loss(mp_path_t *p, uint32_t lost_bytes);
void mp_refill_pacing(mp_path_t *p, float dt_us);
path_pick_t mp_pick_paths_simd(const mp_path_t paths[MP_NUM_PATHS], uint32_t stream_prio, uint32_t pkt_len);

void mp_conn_init(mp_conn_t *c);
uint32_t mp_schedule_tick(mp_conn_t *c, uint64_t now_us, uint64_t *rng, uint32_t tick_idx);

#endif
