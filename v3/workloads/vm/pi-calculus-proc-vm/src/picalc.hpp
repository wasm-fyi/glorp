#pragma once
#include <stdint.h>

extern "C" {
void pi_gc_reset(void);
int32_t pi_gc_new_chan(void);
int32_t pi_gc_new_sum(void);
void pi_gc_send(int32_t ch, int32_t payload, int32_t ck, int32_t a0, int32_t a1, int32_t sid);
void pi_gc_recv(int32_t ch, int32_t ck, int32_t a0, int32_t a1, int32_t sid);
int32_t pi_gc_reduce_all(int32_t max_steps);
int32_t pi_gc_get_stat(int32_t which);
}

enum PiContKind : int32_t {
    CONT_SINK = 0,
    CONT_RELAY = 1,
    CONT_SERVER_REPLY = 2,
    CONT_RING_PASS = 3
};

uint64_t run_pi_network(int32_t net_id, uint32_t seed);
