#include "tasks.hpp"
#include "glorp_shim.h"

namespace coro {

// Nested recursive subroutine frame pushed onto a fiber's shadow stack
struct HashChildFrame {
    uint64_t seed;
    uint32_t depth;
    uint32_t rounds;
    uint64_t acc;
};

struct ProducerFrame {
    uint32_t emitted;
    uint32_t total;
    uint32_t chan_id;
    uint64_t rng;
    uint32_t waiting_child;
    uint64_t child_res;
};

struct TransformFrame {
    uint32_t in_chan;
    uint32_t out_chan;
    uint32_t processed;
    uint32_t target;
    Packet cur_pkt;
    uint32_t has_pkt;
    uint32_t waiting_child;
};

struct SortFrame {
    int32_t *arr;
    int32_t lo;
    int32_t hi;
    int32_t pivot_idx;
    uint8_t phase;
};

struct ConsumerFrame {
    uint32_t in_chan;
    uint32_t expected;
    uint32_t seen;
    uint32_t barrier_gen;
    uint64_t sum;
};

struct SupervisorFrame {
    uint16_t start_id;
    uint16_t end_id;
    uint16_t cur_id;
    uint64_t combined;
};

static inline uint64_t mix64(uint64_t h, uint64_t v) {
    h ^= v;
    h *= 1099511628211ULL;
    return h;
}

__attribute__((noinline))
static YieldAction hash_child_step(Fiber *f, Scheduler *, void *raw) {
    ShadowFrameHeader *hdr = f->stack.current_header();
    HashChildFrame *cf = static_cast<HashChildFrame *>(raw);

    if (hdr->pc == 0) {
        cf->acc = cf->seed ^ (static_cast<uint64_t>(cf->depth) << 16);
        hdr->pc = 1;
        if (cf->depth > 0 && (cf->depth & 1u) == 0) {
            // Push deeper recursive shadow-stack frame before yielding
            HashChildFrame *sub = static_cast<HashChildFrame *>(
                f->stack.push_frame(sizeof(HashChildFrame), hash_child_step));
            if (sub) {
                sub->seed = glorp_splitmix64(&cf->acc);
                sub->depth = cf->depth - 1;
                sub->rounds = 4;
                return YieldAction::YIELD;
            }
        }
    }

    if (hdr->pc == 1) {
        for (uint32_t r = 0; r < cf->rounds; ++r) {
            cf->acc = glorp_splitmix64(&cf->acc) ^ (static_cast<uint64_t>(r) * 0x517cc1b727220a95ULL);
        }
        f->result = cf->acc;
        f->checksum = mix64(f->checksum, cf->acc);
        return YieldAction::COMPLETE;
    }
    return YieldAction::COMPLETE;
}

__attribute__((noinline))
static YieldAction producer_step(Fiber *f, Scheduler *sched, void *raw) {
    ShadowFrameHeader *hdr = f->stack.current_header();
    ProducerFrame *pf = static_cast<ProducerFrame *>(raw);

    if (hdr->pc == 0) {
        uint32_t idx = f->id;
        pf->total = 20;
        pf->emitted = 0;
        pf->chan_id = idx & 1u;
        pf->rng = 0x123456789ABCDEF0ULL ^ (static_cast<uint64_t>(idx) * 0x9e3779b97f4a7c15ULL);
        pf->waiting_child = 0;
        hdr->pc = 1;
    }

    if (hdr->pc == 1) {
        if (pf->waiting_child) {
            pf->waiting_child = 0;
            pf->child_res = f->result;
            hdr->pc = 2;
        } else {
            if (pf->emitted >= pf->total) {
                f->result = pf->rng;
                return YieldAction::COMPLETE;
            }
            // Push a nested shadow-stack subroutine every 4th packet
            if ((pf->emitted & 3u) == 0) {
                HashChildFrame *cf = static_cast<HashChildFrame *>(
                    f->stack.push_frame(sizeof(HashChildFrame), hash_child_step));
                if (cf) {
                    cf->seed = glorp_splitmix64(&pf->rng);
                    cf->depth = 2 + (pf->emitted & 3u);
                    cf->rounds = 5;
                    pf->waiting_child = 1;
                    return YieldAction::CONTINUE;
                }
            }
            pf->child_res = glorp_splitmix64(&pf->rng);
            hdr->pc = 2;
        }
    }

    if (hdr->pc == 2) {
        Packet pkt{pf->child_res, f->id, pf->emitted};
        YieldAction act = sched->send_packet(f, pf->chan_id, pkt);
        if (act == YieldAction::BLOCKED) {
            return YieldAction::BLOCKED;
        }
        f->checksum = mix64(f->checksum, pkt.value);
        pf->emitted += 1;
        hdr->pc = 1;
        if ((pf->emitted & 1u) == 0) {
            return YieldAction::YIELD;
        }
        return YieldAction::CONTINUE;
    }

    return YieldAction::COMPLETE;
}

__attribute__((noinline))
static YieldAction transform_step(Fiber *f, Scheduler *sched, void *raw) {
    ShadowFrameHeader *hdr = f->stack.current_header();
    TransformFrame *tf = static_cast<TransformFrame *>(raw);

    if (hdr->pc == 0) {
        tf->in_chan = f->id & 1u;
        tf->out_chan = 2u + (f->id & 1u);
        tf->processed = 0;
        tf->target = 20;
        tf->has_pkt = 0;
        tf->waiting_child = 0;
        hdr->pc = 1;
    }

    if (hdr->pc == 1) {
        if (tf->processed >= tf->target) {
            f->result = tf->processed;
            return YieldAction::COMPLETE;
        }
        if (!tf->has_pkt) {
            YieldAction act = sched->recv_packet(f, tf->in_chan, &tf->cur_pkt);
            if (act == YieldAction::BLOCKED) {
                return YieldAction::BLOCKED;
            }
            tf->has_pkt = 1;
        }
        if (!tf->waiting_child && (tf->processed % 5u) == 0) {
            HashChildFrame *cf = static_cast<HashChildFrame *>(
                f->stack.push_frame(sizeof(HashChildFrame), hash_child_step));
            if (cf) {
                cf->seed = tf->cur_pkt.value;
                cf->depth = 2;
                cf->rounds = 4;
                tf->waiting_child = 1;
                return YieldAction::CONTINUE;
            }
        }
        if (tf->waiting_child) {
            tf->cur_pkt.value ^= f->result;
            tf->waiting_child = 0;
        } else {
            uint64_t x = tf->cur_pkt.value;
            tf->cur_pkt.value = glorp_splitmix64(&x);
        }
        hdr->pc = 2;
    }

    if (hdr->pc == 2) {
        YieldAction act = sched->send_packet(f, tf->out_chan, tf->cur_pkt);
        if (act == YieldAction::BLOCKED) {
            return YieldAction::BLOCKED;
        }
        f->checksum = mix64(f->checksum, tf->cur_pkt.value);
        tf->has_pkt = 0;
        tf->processed += 1;
        hdr->pc = 1;
        return YieldAction::YIELD;
    }

    return YieldAction::COMPLETE;
}

__attribute__((noinline))
static YieldAction sort_step(Fiber *f, Scheduler *, void *raw) {
    ShadowFrameHeader *hdr = f->stack.current_header();
    SortFrame *sf = static_cast<SortFrame *>(raw);

    if (hdr->pc == 0) {
        if (!sf->arr) {
            SortContext *ctx = static_cast<SortContext *>(f->user_arg);
            sf->arr = ctx->data;
            sf->lo = 0;
            sf->hi = static_cast<int32_t>(ctx->len) - 1;
        }
        if (sf->lo >= sf->hi) {
            return YieldAction::COMPLETE;
        }
        // Lomuto partition with median-of-three pivot
        int32_t mid = sf->lo + (sf->hi - sf->lo) / 2;
        if (sf->arr[mid] < sf->arr[sf->lo]) {
            int32_t t = sf->arr[mid]; sf->arr[mid] = sf->arr[sf->lo]; sf->arr[sf->lo] = t;
        }
        if (sf->arr[sf->hi] < sf->arr[sf->lo]) {
            int32_t t = sf->arr[sf->hi]; sf->arr[sf->hi] = sf->arr[sf->lo]; sf->arr[sf->lo] = t;
        }
        if (sf->arr[mid] < sf->arr[sf->hi]) {
            int32_t t = sf->arr[mid]; sf->arr[mid] = sf->arr[sf->hi]; sf->arr[sf->hi] = t;
        }
        int32_t pivot = sf->arr[sf->hi];
        int32_t i = sf->lo - 1;
        for (int32_t j = sf->lo; j < sf->hi; ++j) {
            if (sf->arr[j] <= pivot) {
                ++i;
                int32_t t = sf->arr[i]; sf->arr[i] = sf->arr[j]; sf->arr[j] = t;
            }
        }
        int32_t t = sf->arr[i + 1]; sf->arr[i + 1] = sf->arr[sf->hi]; sf->arr[sf->hi] = t;
        sf->pivot_idx = i + 1;
        f->checksum = mix64(f->checksum, static_cast<uint64_t>(sf->pivot_idx) ^ static_cast<uint64_t>(pivot));
        hdr->pc = 1;

        // Push left recursive quicksort frame onto fiber's shadow stack
        if (sf->lo < sf->pivot_idx - 1) {
            SortFrame *left = static_cast<SortFrame *>(
                f->stack.push_frame(sizeof(SortFrame), sort_step));
            if (left) {
                left->arr = sf->arr;
                left->lo = sf->lo;
                left->hi = sf->pivot_idx - 1;
                return YieldAction::YIELD;
            }
        }
    }

    if (hdr->pc == 1) {
        hdr->pc = 2;
        if (sf->pivot_idx + 1 < sf->hi) {
            SortFrame *right = static_cast<SortFrame *>(
                f->stack.push_frame(sizeof(SortFrame), sort_step));
            if (right) {
                right->arr = sf->arr;
                right->lo = sf->pivot_idx + 1;
                right->hi = sf->hi;
                return YieldAction::YIELD;
            }
        }
    }

    f->result = static_cast<uint64_t>(sf->hi - sf->lo + 1);
    return YieldAction::COMPLETE;
}

__attribute__((noinline))
static YieldAction consumer_step(Fiber *f, Scheduler *sched, void *raw) {
    ShadowFrameHeader *hdr = f->stack.current_header();
    ConsumerFrame *cf = static_cast<ConsumerFrame *>(raw);

    if (hdr->pc == 0) {
        cf->in_chan = 2u + (f->id & 1u);
        cf->expected = 40;
        cf->seen = 0;
        cf->barrier_gen = sched->barrier.generation;
        cf->sum = 0;
        hdr->pc = 1;
    }

    if (hdr->pc == 1) {
        if (cf->seen >= cf->expected) {
            hdr->pc = 2;
        } else {
            Packet pkt{};
            YieldAction act = sched->recv_packet(f, cf->in_chan, &pkt);
            if (act == YieldAction::BLOCKED) {
                return YieldAction::BLOCKED;
            }
            cf->sum ^= pkt.value;
            f->checksum = mix64(f->checksum, pkt.value ^ pkt.tag);
            cf->seen += 1;
            if ((cf->seen & 3u) == 0) {
                return YieldAction::YIELD;
            }
            return YieldAction::CONTINUE;
        }
    }

    if (hdr->pc == 2) {
        YieldAction act = sched->wait_barrier(f, &cf->barrier_gen);
        if (act == YieldAction::BLOCKED) {
            return YieldAction::BLOCKED;
        }
        f->result = cf->sum;
        return YieldAction::COMPLETE;
    }

    return YieldAction::COMPLETE;
}

__attribute__((noinline))
static YieldAction supervisor_step(Fiber *f, Scheduler *sched, void *raw) {
    ShadowFrameHeader *hdr = f->stack.current_header();
    SupervisorFrame *sf = static_cast<SupervisorFrame *>(raw);

    if (hdr->pc == 0) {
        sf->start_id = (f->id == 14) ? 0 : 8;
        sf->end_id = (f->id == 14) ? 8 : 14;
        sf->cur_id = sf->start_id;
        sf->combined = 0;
        hdr->pc = 1;
    }

    while (sf->cur_id < sf->end_id) {
        YieldAction act = sched->join_fiber(f, sf->cur_id);
        if (act == YieldAction::BLOCKED) {
            return YieldAction::BLOCKED;
        }
        sf->combined = mix64(sf->combined, sched->fibers[sf->cur_id].checksum);
        sf->cur_id += 1;
    }

    f->result = sf->combined;
    f->checksum = mix64(f->checksum, sf->combined);
    return YieldAction::COMPLETE;
}

void spawn_workload_fibers(Scheduler &sched, SortContext *sort_ctxs) {
    // 2 consumers synchronize at the barrier
    sched.barrier.init(2);

    // Fibers 0..3: Producers
    for (uint32_t i = 0; i < 4; ++i) {
        sched.spawn(1, producer_step, sizeof(ProducerFrame), nullptr);
    }
    // Fibers 4..7: Channel transform workers
    for (uint32_t i = 4; i < 8; ++i) {
        sched.spawn(1, transform_step, sizeof(TransformFrame), nullptr);
    }
    // Fibers 8..11: Parallel cooperative quicksort workers using recursive shadow stacks
    for (uint32_t i = 8; i < 12; ++i) {
        sched.spawn(2, sort_step, sizeof(SortFrame), &sort_ctxs[i - 8]);
    }
    // Fibers 12..13: High-priority consumers
    for (uint32_t i = 12; i < 14; ++i) {
        sched.spawn(0, consumer_step, sizeof(ConsumerFrame), nullptr);
    }
    // Fibers 14..15: Supervisors joining worker groups
    sched.spawn(3, supervisor_step, sizeof(SupervisorFrame), nullptr);
    sched.spawn(3, supervisor_step, sizeof(SupervisorFrame), nullptr);
}

} // namespace coro
