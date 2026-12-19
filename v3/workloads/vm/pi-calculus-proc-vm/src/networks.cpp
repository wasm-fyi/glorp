#include "picalc.hpp"

uint64_t run_pi_network(int32_t net_id, uint32_t seed) {
    pi_gc_reset();

    if (net_id == 0) {
        // Network 0: Milner Mobile-Channel Handover Protocol (scope extrusion chains)
        for (int32_t g = 0; g < 6; g++) {
            int32_t ch_ho = pi_gc_new_chan();
            int32_t ch_mob = pi_gc_new_chan();
            pi_gc_recv(ch_ho, CONT_RELAY, static_cast<int32_t>(seed & 255u) + g, 4, -1);
            pi_gc_send(ch_ho, ch_mob, CONT_SINK, g * 17, 0, -1);
            pi_gc_recv(ch_mob, CONT_RELAY, g * 31, 3, -1);
        }
    } else if (net_id == 1) {
        // Network 1: Replicated Server !req(reply).reply_bar<tok> serving 16 private reply channels
        int32_t ch_req = pi_gc_new_chan();
        pi_gc_recv(ch_req, CONT_SERVER_REPLY, ch_req, 16, -1);
        for (int32_t c = 0; c < 16; c++) {
            int32_t ch_rep = pi_gc_new_chan();
            pi_gc_send(ch_req, ch_rep, CONT_SINK, static_cast<int32_t>(seed) + c, 0, -1);
            pi_gc_recv(ch_rep, CONT_SINK, c * 19 + 7, 0, -1);
        }
    } else if (net_id == 2) {
        // Network 2: Guarded Process Sum Arbiter (a(x).P + b(y).Q) cancelling unchosen branch!
        for (int32_t k = 0; k < 12; k++) {
            int32_t ca = pi_gc_new_chan();
            int32_t cb = pi_gc_new_chan();
            int32_t sum_id = pi_gc_new_sum();
            pi_gc_recv(ca, CONT_SINK, k * 11 + 1, 0, sum_id);
            pi_gc_recv(cb, CONT_SINK, k * 23 + 2, 0, sum_id);
            if (((seed + static_cast<uint32_t>(k)) & 1u) == 0u) {
                pi_gc_send(ca, k + 100, CONT_SINK, 1, 0, -1);
                pi_gc_send(cb, k + 200, CONT_SINK, 2, 0, -1);
            } else {
                pi_gc_send(cb, k + 200, CONT_SINK, 2, 0, -1);
                pi_gc_send(ca, k + 100, CONT_SINK, 1, 0, -1);
            }
        }
    } else {
        // Network 3: 6-node Mobile Token Ring with guarded-sum shortcuts
        int32_t ring[6];
        for (int32_t i = 0; i < 6; i++) ring[i] = pi_gc_new_chan();
        for (int32_t round = 0; round < 3; round++) {
            for (int32_t i = 0; i < 6; i++) {
                pi_gc_recv(ring[i], CONT_RING_PASS, ring[(i + 1) % 6], 5 - i, -1);
            }
            pi_gc_send(ring[0], static_cast<int32_t>(seed & 63u) + round, CONT_SINK, round, 0, -1);
        }
    }

    uint32_t h = static_cast<uint32_t>(pi_gc_reduce_all(512));
    uint32_t rdv = static_cast<uint32_t>(pi_gc_get_stat(0));
    uint32_t crefs = static_cast<uint32_t>(pi_gc_get_stat(1));
    uint32_t fch = static_cast<uint32_t>(pi_gc_get_stat(2));
    uint64_t hi = static_cast<uint64_t>(h ^ (rdv << 16));
    uint64_t lo = static_cast<uint64_t>(crefs * 2654435761u ^ fch);
    return (hi << 32) | lo;
}
