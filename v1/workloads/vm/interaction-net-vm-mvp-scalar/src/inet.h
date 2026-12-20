#ifndef INET_H
#define INET_H

#include <stdint.h>
#include <stdbool.h>

#define INET_MAX_CELLS 8192
#define INET_MAX_STACK 4096

typedef enum {
    AGENT_FREE = 0,
    AGENT_ROOT = 1,
    AGENT_ERA  = 2,
    AGENT_CON  = 3,
    AGENT_DUP  = 4,
    AGENT_NUM  = 5,
    AGENT_OP   = 6,
    AGENT_OP1  = 7
} AgentKind;

typedef enum {
    OP_ADD = 0,
    OP_SUB = 1,
    OP_MUL = 2,
    OP_XOR = 3
} BinOpKind;

/* Packed port reference: upper 28 bits = cell index, lower 4 bits = port index (0..2) */
typedef uint32_t PortRef;
#define PORT_NONE 0xFFFFFFFFu

static inline PortRef pack_port(uint32_t cell, uint32_t port) {
    return (cell << 4) | (port & 0xFu);
}

static inline uint32_t port_cell(PortRef r) {
    return r >> 4;
}

static inline uint32_t port_idx(PortRef r) {
    return r & 0xFu;
}

typedef struct {
    uint8_t kind;
    uint8_t arity;
    int8_t  op_tag;     /* BinOpKind or signed level delta */
    int16_t level;      /* DUP level (signed for sign-extension checks) */
    int32_t value;      /* NUM value or OP1 left operand */
    PortRef port[3];    /* port[0] = principal, port[1..2] = auxiliary */
} AgentCell;

typedef struct {
    uint32_t a;
    uint32_t b;
} ActivePair;

typedef struct {
    AgentCell *cells;
    uint32_t  *free_list;
    uint32_t   free_top;
    uint32_t   next_cell;
    ActivePair *stack;
    uint32_t   stack_top;
    uint32_t   root_cell;
    uint64_t   steps;
    uint64_t   annihilations;
    uint64_t   commutations;
    uint64_t   erasures;
    uint64_t   arith_ops;
    double     weighted_work;
} INet;

INet *inet_create(void);
uint32_t inet_alloc(INet *net, AgentKind kind, uint8_t arity);
void inet_free(INet *net, uint32_t idx);
void inet_connect(INet *net, uint32_t a, uint32_t pa, uint32_t b, uint32_t pb);
uint32_t inet_reduce(INet *net, uint32_t max_steps);
int32_t inet_read_root_int(const INet *net, bool *ok);

uint64_t run_lambda_suite(void);

#endif
