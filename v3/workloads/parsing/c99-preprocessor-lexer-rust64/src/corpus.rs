/// Virtual standard & project header table for `#include "..."`
pub const VIRTUAL_HEADERS: &[(&[u8], &[u8])] = &[
    (
        b"stdint.h",
        br#"
#ifndef GLORP_STDINT_H
#define GLORP_STDINT_H
typedef signed char int8_t;
typedef unsigned char uint8_t;
typedef short int16_t;
typedef unsigned short uint16_t;
typedef int int32_t;
typedef unsigned int uint32_t;
typedef long long int64_t;
typedef unsigned long long uint64_t;
typedef unsigned long size_t;
typedef _Bool bool;
#define true 1
#define false 0
#define UINT32_MAX 0xFFFFFFFFu
#define INT32_MIN (-2147483647 - 1)
#endif
"#,
    ),
    (
        b"config.h",
        br#"
#ifndef GLORP_CONFIG_H
#define GLORP_CONFIG_H
#define ENGINE_MAJOR 2
#define ENGINE_MINOR 5
#define ENGINE_PATCH 11
#define ENGINE_VERSION ((ENGINE_MAJOR << 16) | (ENGINE_MINOR << 8) | ENGINE_PATCH)
#define FEATURE_SIMD 1
#define FEATURE_RING_MASK 0xFF
#define RING_CAPACITY (FEATURE_RING_MASK + 1)
#define ALIGN_BYTES 16
#endif
"#,
    ),
    (
        b"macros.h",
        br#"
#ifndef GLORP_MACROS_H
#define GLORP_MACROS_H
#define STR_IMPL(x) #x
#define STR(x) STR_IMPL(x)
#define CAT_IMPL(a, b) a ## b
#define CAT(a, b) CAT_IMPL(a, b)
#define MIN(a, b) ((a) < (b) ? (a) : (b))
#define MAX(a, b) ((a) > (b) ? (a) : (b))
#define CLAMP(x, lo, hi) MIN(MAX((x), (lo)), (hi))
#define ARRAY_LEN(arr) (sizeof(arr) / sizeof((arr)[0]))
#define MAKE_TAG(prefix, num) CAT(prefix, num)
#define DEFINE_RING(T, NAME) \
    typedef struct NAME { \
        T data[RING_CAPACITY]; \
        uint32_t head; \
        uint32_t tail; \
        const char *label; \
    } NAME; \
    static inline uint32_t CAT(NAME, _len)(const NAME *r) { \
        return (r->tail - r->head) & FEATURE_RING_MASK; \
    } \
    static inline int CAT(NAME, _push)(NAME *r, T val) { \
        if (CAT(NAME, _len)(r) >= FEATURE_RING_MASK) return -1; \
        r->data[r->tail & FEATURE_RING_MASK] = val; \
        r->tail = (r->tail + 1u) & FEATURE_RING_MASK; \
        return 0; \
    }
#define LOG_RECORD(tag, ...) make_log(STR(tag), __LINE__, __COUNTER__, __VA_ARGS__)
#endif
"#,
    ),
];

/// Translation Unit 1: Heavy macro metaprogramming (`#`, `##`, variadic, `#if` constant evaluator,
/// blue-paint self-referential macro hiding, double-include guard idempotency, typedefs & structs)
pub const TU_RING_ENGINE: &[u8] = br#"
#include "stdint.h"
#include "config.h"
#include "macros.h"
/* Re-include guarded header to verify #ifndef include guard suppression */
#include "stdint.h"
#include "config.h"

#if !defined(ENGINE_VERSION) || ((ENGINE_MAJOR * 100 + ENGINE_MINOR) < 204)
#error "Unsupported engine version"
#elif (ENGINE_MAJOR == 2) && ((ENGINE_MINOR > 4) ? (ALIGN_BYTES == 16) : 0)
#define ACTIVE_MODE 1
#define MODE_NAME "fast-aligned" " v2.5"
#else
#define ACTIVE_MODE 0
#define MODE_NAME "fallback"
#endif

/* Test undefined identifier evaluating to 0 inside #if */
#if UNKNOWN_FLAG_XYZ + 3 == 3 && !(0x10 & 0x0F) && (1 << 4) == 16
#define IF_EVAL_OK 1
#endif

/* Test #undef and redefinition */
#define TEMP_BIAS 100
#undef TEMP_BIAS
#ifndef TEMP_BIAS
#define TEMP_BIAS 256
#endif

/* Test Prosser blue-paint self-referential macro non-recursion */
#define SELF_ADD (SELF_ADD + 1)
#define PING PONG
#define PONG (PING + 2)

typedef int (*Comparator)(const void *lhs, const void *rhs);

typedef enum PacketKind {
    PKT_NONE = 0,
    PKT_DATA = 1 << 0,
    PKT_ACK  = 1 << 1,
    PKT_CTRL = 1 << 2,
    PKT_FIN  = 8
} PacketKind;

typedef struct PacketHeader {
    uint32_t seq;
    uint16_t len;
    uint16_t flags;
    PacketKind kind;
    union {
        uint64_t ts_ns;
        uint32_t words[2];
    } meta;
} PacketHeader;

_Static_assert(sizeof(PacketHeader) >= 16, "header size check");

/* Macro-generated typed ring buffers using token pasting `##` */
DEFINE_RING(uint32_t, U32Ring)
DEFINE_RING(PacketHeader, PktRing)

typedef struct LogEntry {
    const char *tag;
    int line;
    int counter;
    uint32_t a;
    uint32_t b;
} LogEntry;

static LogEntry make_log(const char *tag, int line, int seq, uint32_t a, uint32_t b) {
    LogEntry e = { .tag = tag, .line = line, .counter = seq, .a = a, .b = b };
    return e;
}

static uint32_t hash_mix(uint32_t h, uint32_t v) {
    h ^= v + 0x9e3779b9u + (h << 6) + (h >> 2);
    return h;
}

/* Exercises typedef vs variable shadowing, casts vs calls, compound literals, and C99 loops */
uint32_t process_packets(U32Ring * restrict rx, PktRing * restrict tx, uint32_t seed) {
    uint32_t acc = (uint32_t)(seed ^ (uint32_t)ENGINE_VERSION ^ (uint32_t)TEMP_BIAS);
    int SELF_ADD = 10;
    int PING = 7;
    acc += (uint32_t)(SELF_ADD + PONG);

    const char *banner = MODE_NAME " [" STR(ENGINE_MAJOR) "." STR(ENGINE_MINOR) "]";
    if (banner[0] != '\0') {
        acc = hash_mix(acc, (uint32_t)__STDC_VERSION__);
    }

    for (size_t i = 0; i < 32; i++) {
        uint32_t clamped = CLAMP((uint32_t)(i * 19u + seed), 16u, 512u);
        U32Ring_push(rx, clamped);
        PacketHeader pkt = (PacketHeader){
            .seq = (uint32_t)i,
            .len = (uint16_t)(clamped & 0xFFFFu),
            .flags = (uint16_t)(ACTIVE_MODE ? 0x03 : 0x01),
            .kind = (i & 1) ? PKT_DATA : PKT_ACK
        };
        PktRing_push(tx, pkt);
        acc = hash_mix(acc, U32Ring_len(rx) + PktRing_len(tx));
    }

    /* Typedef shadowing test: inner `uint16_t` variable shadows outer typedef `uint16_t`! */
    {
        int uint16_t = 42;
        int factor = 3;
        int prod = uint16_t * factor;
        acc = hash_mix(acc, (uint32_t)prod);
    }
    /* Outside block, `uint16_t` is once again a typedef (cast + pointer decl)! */
    uint16_t *ptr_check = (uint16_t *)0;
    if (ptr_check == 0) {
        LogEntry lg = LOG_RECORD(RING_OK, acc, (uint32_t)sizeof(U32Ring));
        acc = hash_mix(acc, lg.a ^ lg.b ^ (uint32_t)lg.counter);
    }

    return acc;
}
"#;

/// Translation Unit 2: C99 State Machine, Switch/Case, Goto/Labels, Bitfields, Function Pointers,
/// Nested Struct/Union/Enum, and Conditional Compilation Matrix
pub const TU_STATE_MACHINE: &[u8] = br#"
#include "stdint.h"
#include "config.h"
#include "macros.h"

#define STATE_COUNT 6
#define TRANS(from, ev) (((from) << 4) | ((ev) & 0x0F))
#define CASE_STATE(st, next_st, cost) \
    case st: \
        fsm->state = next_st; \
        fsm->energy += (cost); \
        fsm->last_tag = STR(st); \
        break

typedef enum FsmState {
    ST_INIT = 0,
    ST_HANDSHAKE,
    ST_AUTH,
    ST_STREAM,
    ST_DRAIN,
    ST_CLOSED
} FsmState;

typedef struct FsmFlags {
    unsigned int active : 1;
    unsigned int encrypted : 1;
    unsigned int priority : 3;
    unsigned int reserved : 3;
} FsmFlags;

typedef struct Fsm {
    FsmState state;
    uint32_t energy;
    uint32_t steps;
    FsmFlags flags;
    const char *last_tag;
    int (*on_step)(struct Fsm *self, uint32_t ev);
} Fsm;

static int default_hook(Fsm *self, uint32_t ev) {
    uint32_t mix = (self->energy ^ (ev * 2654435761u));
    return (int)(mix & 0x7FFFFFFFu);
}

uint32_t run_fsm_trace(Fsm *fsm, const uint8_t *events, size_t n) {
    uint32_t checksum = 0x811c9dc5u;
    size_t idx = 0;

    if (fsm == 0 || events == 0) {
        goto bail;
    }

    fsm->on_step = default_hook;

    do {
        if (idx >= n) {
            break;
        }
        uint32_t ev = (uint32_t)events[idx];
        idx++;
        fsm->steps++;

        switch (fsm->state) {
            CASE_STATE(ST_INIT, ST_HANDSHAKE, 10u);
            CASE_STATE(ST_HANDSHAKE, ST_AUTH, 25u);
            CASE_STATE(ST_AUTH, ST_STREAM, 40u);
            case ST_STREAM:
                if (ev == 0) {
                    fsm->state = ST_DRAIN;
                    continue;
                }
                fsm->energy += (ev & 7u) * 3u;
                break;
            CASE_STATE(ST_DRAIN, ST_CLOSED, 5u);
            default:
                fsm->state = ST_INIT;
                break;
        }

        int hook_val = fsm->on_step(fsm, ev);
        checksum ^= (uint32_t)hook_val + (uint32_t)TRANS((uint32_t)fsm->state, ev);
        checksum *= 16777619u;
    } while (idx < n);

bail:
    return checksum ^ fsm->energy ^ (uint32_t)__COUNTER__;
}
"#;
