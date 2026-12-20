#include "inet.h"
#include "glorp_shim.h"

INet *inet_create(void) {
    INet *net = (INet *)glorp_calloc(1, sizeof(INet));
    net->cells = (AgentCell *)glorp_calloc(INET_MAX_CELLS, sizeof(AgentCell));
    net->free_list = (uint32_t *)glorp_calloc(INET_MAX_CELLS, sizeof(uint32_t));
    net->stack = (ActivePair *)glorp_calloc(INET_MAX_STACK, sizeof(ActivePair));
    net->free_top = 0;
    net->next_cell = 0;
    net->stack_top = 0;
    net->root_cell = inet_alloc(net, AGENT_ROOT, 0);
    return net;
}

uint32_t inet_alloc(INet *net, AgentKind kind, uint8_t arity) {
    uint32_t idx;
    if (net->free_top > 0) {
        idx = net->free_list[--net->free_top];
    } else if (net->next_cell < INET_MAX_CELLS) {
        idx = net->next_cell++;
    } else {
        return 0xFFFFFFFFu;
    }
    AgentCell *c = &net->cells[idx];
    c->kind = (uint8_t)kind;
    c->arity = arity;
    c->op_tag = 0;
    c->level = 0;
    c->value = 0;
    c->port[0] = PORT_NONE;
    c->port[1] = PORT_NONE;
    c->port[2] = PORT_NONE;
    return idx;
}

void inet_free(INet *net, uint32_t idx) {
    if (idx >= INET_MAX_CELLS) return;
    net->cells[idx].kind = AGENT_FREE;
    if (net->free_top < INET_MAX_CELLS) {
        net->free_list[net->free_top++] = idx;
    }
}

void inet_connect(INet *net, uint32_t a, uint32_t pa, uint32_t b, uint32_t pb) {
    if (a >= INET_MAX_CELLS || b >= INET_MAX_CELLS) return;
    net->cells[a].port[pa] = pack_port(b, pb);
    net->cells[b].port[pb] = pack_port(a, pa);
    if (pa == 0 && pb == 0 && a != b) {
        if (net->cells[a].kind != AGENT_ROOT && net->cells[b].kind != AGENT_ROOT) {
            if (net->stack_top < INET_MAX_STACK) {
                net->stack[net->stack_top++] = (ActivePair){a, b};
            }
        }
    }
}

static inline void inet_connect_ref(INet *net, uint32_t a, uint32_t pa, PortRef target) {
    if (target == PORT_NONE) return;
    uint32_t b = port_cell(target);
    uint32_t pb = port_idx(target);
    inet_connect(net, a, pa, b, pb);
}

/* Wire two existing endpoints together after their intermediate agents annihilate. */
static void inet_link_ports(INet *net, PortRef r1, PortRef r2, uint32_t self_a, uint32_t self_b) {
    if (r1 == PORT_NONE || r2 == PORT_NONE) return;
    uint32_t c1 = port_cell(r1), p1 = port_idx(r1);
    uint32_t c2 = port_cell(r2), p2 = port_idx(r2);
    /* Closed self-loop across the two annihilating ports: disappears cleanly. */
    if ((c1 == self_a || c1 == self_b) && (c2 == self_a || c2 == self_b)) {
        return;
    }
    inet_connect(net, c1, p1, c2, p2);
}

static int32_t eval_binop(int8_t op_tag, int32_t lhs, int32_t rhs) {
    /* Sign-extend 8-bit op_tag explicitly before switching */
    int32_t tag = (int32_t)op_tag;
    switch (tag) {
        case OP_ADD: return (int32_t)((uint32_t)lhs + (uint32_t)rhs);
        case OP_SUB: return (int32_t)((uint32_t)lhs - (uint32_t)rhs);
        case OP_MUL: return (int32_t)((uint32_t)lhs * (uint32_t)rhs);
        case OP_XOR: return lhs ^ rhs;
        default:     return lhs + rhs + tag;
    }
}

static void step_erase(INet *net, uint32_t era_idx, uint32_t other_idx) {
    AgentCell other = net->cells[other_idx];
    for (uint8_t i = 1; i <= other.arity; i++) {
        PortRef dst = other.port[i];
        if (dst != PORT_NONE) {
            uint32_t e = inet_alloc(net, AGENT_ERA, 0);
            if (e != 0xFFFFFFFFu) {
                inet_connect_ref(net, e, 0, dst);
            }
        }
    }
    inet_free(net, era_idx);
    inet_free(net, other_idx);
    net->erasures++;
    net->weighted_work += 0.75;
}

static void step_commute_2x2(INet *net, uint32_t a, uint32_t b) {
    AgentCell ca = net->cells[a];
    AgentCell cb = net->cells[b];

    uint32_t a1 = inet_alloc(net, (AgentKind)ca.kind, ca.arity);
    uint32_t a2 = inet_alloc(net, (AgentKind)ca.kind, ca.arity);
    uint32_t b1 = inet_alloc(net, (AgentKind)cb.kind, cb.arity);
    uint32_t b2 = inet_alloc(net, (AgentKind)cb.kind, cb.arity);
    if (a1 == 0xFFFFFFFFu || a2 == 0xFFFFFFFFu || b1 == 0xFFFFFFFFu || b2 == 0xFFFFFFFFu) {
        return;
    }

    net->cells[a1].level = ca.level;
    net->cells[a1].op_tag = ca.op_tag;
    net->cells[a2].level = ca.level;
    net->cells[a2].op_tag = ca.op_tag;

    net->cells[b1].level = cb.level;
    net->cells[b1].op_tag = cb.op_tag;
    net->cells[b2].level = cb.level;
    net->cells[b2].op_tag = cb.op_tag;

    inet_connect(net, a1, 1, b1, 1);
    inet_connect(net, a1, 2, b2, 1);
    inet_connect(net, a2, 1, b1, 2);
    inet_connect(net, a2, 2, b2, 2);

    inet_connect_ref(net, b1, 0, ca.port[1]);
    inet_connect_ref(net, b2, 0, ca.port[2]);
    inet_connect_ref(net, a1, 0, cb.port[1]);
    inet_connect_ref(net, a2, 0, cb.port[2]);

    inet_free(net, a);
    inet_free(net, b);
    net->commutations++;
    int32_t lvl_diff = (int32_t)ca.level - (int32_t)cb.level;
    net->weighted_work += 2.25 + (double)(lvl_diff & 7) * 0.125;
}

static void step_dup_op1(INet *net, uint32_t dup_idx, uint32_t op1_idx) {
    AgentCell cd = net->cells[dup_idx];
    AgentCell co = net->cells[op1_idx];
    uint32_t o1 = inet_alloc(net, AGENT_OP1, 1);
    uint32_t o2 = inet_alloc(net, AGENT_OP1, 1);
    uint32_t d1 = inet_alloc(net, AGENT_DUP, 2);
    if (o1 == 0xFFFFFFFFu || o2 == 0xFFFFFFFFu || d1 == 0xFFFFFFFFu) return;

    net->cells[o1].op_tag = co.op_tag;
    net->cells[o1].value = co.value;
    net->cells[o2].op_tag = co.op_tag;
    net->cells[o2].value = co.value;
    net->cells[d1].level = cd.level;

    inet_connect(net, o1, 1, d1, 1);
    inet_connect(net, o2, 1, d1, 2);
    inet_connect_ref(net, d1, 0, co.port[1]);
    inet_connect_ref(net, o1, 0, cd.port[1]);
    inet_connect_ref(net, o2, 0, cd.port[2]);

    inet_free(net, dup_idx);
    inet_free(net, op1_idx);
    net->commutations++;
    net->weighted_work += 1.75;
}

uint32_t inet_reduce(INet *net, uint32_t max_steps) {
    while (net->stack_top > 0 && net->steps < max_steps) {
        ActivePair pair = net->stack[--net->stack_top];
        uint32_t a = pair.a;
        uint32_t b = pair.b;
        if (net->cells[a].kind == AGENT_FREE || net->cells[b].kind == AGENT_FREE) {
            continue;
        }
        /* Ensure canonical ordering by kind for symmetric dispatch */
        if (net->cells[a].kind > net->cells[b].kind) {
            uint32_t t = a; a = b; b = t;
        }
        uint8_t ka = net->cells[a].kind;
        uint8_t kb = net->cells[b].kind;
        net->steps++;

        if (ka == AGENT_ERA) {
            step_erase(net, a, b);
        } else if (ka == AGENT_CON && kb == AGENT_CON) {
            PortRef a1 = net->cells[a].port[1], a2 = net->cells[a].port[2];
            PortRef b1 = net->cells[b].port[1], b2 = net->cells[b].port[2];
            inet_link_ports(net, a1, b1, a, b);
            inet_link_ports(net, a2, b2, a, b);
            inet_free(net, a);
            inet_free(net, b);
            net->annihilations++;
            net->weighted_work += 1.0;
        } else if (ka == AGENT_DUP && kb == AGENT_DUP) {
            /* Sign-extended int16_t level comparison */
            int32_t la = (int32_t)net->cells[a].level;
            int32_t lb = (int32_t)net->cells[b].level;
            if (la == lb) {
                PortRef a1 = net->cells[a].port[1], a2 = net->cells[a].port[2];
                PortRef b1 = net->cells[b].port[1], b2 = net->cells[b].port[2];
                inet_link_ports(net, a1, b1, a, b);
                inet_link_ports(net, a2, b2, a, b);
                inet_free(net, a);
                inet_free(net, b);
                net->annihilations++;
                net->weighted_work += 1.0;
            } else {
                step_commute_2x2(net, a, b);
            }
        } else if (ka == AGENT_CON && kb == AGENT_DUP) {
            step_commute_2x2(net, a, b);
        } else if (ka == AGENT_DUP && kb == AGENT_NUM) {
            int32_t val = net->cells[b].value;
            PortRef p1 = net->cells[a].port[1], p2 = net->cells[a].port[2];
            uint32_t n1 = inet_alloc(net, AGENT_NUM, 0);
            uint32_t n2 = inet_alloc(net, AGENT_NUM, 0);
            if (n1 != 0xFFFFFFFFu && n2 != 0xFFFFFFFFu) {
                net->cells[n1].value = val;
                net->cells[n2].value = val;
                inet_connect_ref(net, n1, 0, p1);
                inet_connect_ref(net, n2, 0, p2);
            }
            inet_free(net, a);
            inet_free(net, b);
            net->commutations++;
            net->weighted_work += 1.25;
        } else if (ka == AGENT_DUP && kb == AGENT_OP) {
            step_commute_2x2(net, a, b);
        } else if (ka == AGENT_DUP && kb == AGENT_OP1) {
            step_dup_op1(net, a, b);
        } else if (ka == AGENT_NUM && kb == AGENT_OP) {
            int32_t lhs = net->cells[a].value;
            int8_t op = net->cells[b].op_tag;
            PortRef arg2 = net->cells[b].port[1];
            PortRef out = net->cells[b].port[2];
            uint32_t u = inet_alloc(net, AGENT_OP1, 1);
            if (u != 0xFFFFFFFFu) {
                net->cells[u].op_tag = op;
                net->cells[u].value = lhs;
                inet_connect_ref(net, u, 0, arg2);
                inet_connect_ref(net, u, 1, out);
            }
            inet_free(net, a);
            inet_free(net, b);
            net->arith_ops++;
            net->weighted_work += 1.125;
        } else if (ka == AGENT_NUM && kb == AGENT_OP1) {
            int32_t rhs = net->cells[a].value;
            int32_t lhs = net->cells[b].value;
            int8_t op = net->cells[b].op_tag;
            PortRef out = net->cells[b].port[1];
            int32_t res = eval_binop(op, lhs, rhs);
            uint32_t n = inet_alloc(net, AGENT_NUM, 0);
            if (n != 0xFFFFFFFFu) {
                net->cells[n].value = res;
                inet_connect_ref(net, n, 0, out);
            }
            inet_free(net, a);
            inet_free(net, b);
            net->arith_ops++;
            net->weighted_work += 1.5;
        }
    }
    return (uint32_t)net->steps;
}

int32_t inet_read_root_int(const INet *net, bool *ok) {
    PortRef r = net->cells[net->root_cell].port[0];
    if (r == PORT_NONE) {
        *ok = false;
        return 0;
    }
    uint32_t c = port_cell(r);
    if (c < INET_MAX_CELLS && net->cells[c].kind == AGENT_NUM) {
        *ok = true;
        return net->cells[c].value;
    }
    *ok = false;
    return 0;
}
