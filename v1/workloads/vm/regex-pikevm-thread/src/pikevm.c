#include "pikevm.h"

typedef struct {
    uint32_t pc;
    int32_t  caps[NUM_SLOTS];
} Thread;

typedef struct {
    Thread  *items;
    uint32_t len;
} ThreadList;

static void copy_caps(int32_t *dst, const int32_t *src) {
    for (int i = 0; i < NUM_SLOTS; i++) dst[i] = src[i];
}

static void add_thread(
    const RegexProg *prog,
    ThreadList *list,
    uint32_t *visited,
    uint32_t gen,
    uint32_t pc,
    const int32_t *caps,
    size_t pos,
    size_t input_len,
    uint64_t *steps
) {
    (*steps)++;
    if (pc >= prog->len || visited[pc] == gen) return;
    visited[pc] = gen;

    const Inst *in = &prog->insts[pc];
    switch ((Opcode)in->op) {
    case OP_JMP:
        add_thread(prog, list, visited, gen, in->x, caps, pos, input_len, steps);
        break;
    case OP_SPLIT:
        add_thread(prog, list, visited, gen, in->x, caps, pos, input_len, steps);
        add_thread(prog, list, visited, gen, in->y, caps, pos, input_len, steps);
        break;
    case OP_SAVE: {
        int32_t next_caps[NUM_SLOTS];
        copy_caps(next_caps, caps);
        if (in->slot < NUM_SLOTS) next_caps[in->slot] = (int32_t)pos;
        add_thread(prog, list, visited, gen, pc + 1, next_caps, pos, input_len, steps);
        break;
    }
    case OP_BOL:
        if (pos == 0) {
            add_thread(prog, list, visited, gen, pc + 1, caps, pos, input_len, steps);
        }
        break;
    case OP_EOL:
        if (pos == input_len) {
            add_thread(prog, list, visited, gen, pc + 1, caps, pos, input_len, steps);
        }
        break;
    default:
        copy_caps(list->items[list->len].caps, caps);
        list->items[list->len].pc = pc;
        list->len++;
        break;
    }
}

static int class_matches(const uint32_t bm[8], uint8_t c) {
    return (bm[c >> 5] >> (c & 31)) & 1u;
}

int pikevm_exec(const RegexProg *prog, const char *input, size_t input_len,
                size_t start_pos, int anchored, int32_t *caps, uint64_t *steps_out) {
    uint32_t n = prog->len;
    ThreadList clist, nlist;
    clist.items = (Thread *)glorp_malloc(n * sizeof(Thread));
    nlist.items = (Thread *)glorp_malloc(n * sizeof(Thread));
    clist.len = 0;
    nlist.len = 0;

    uint32_t *visited = (uint32_t *)glorp_calloc(n, sizeof(uint32_t));
    uint32_t gen = 1;
    uint64_t steps = 0;

    int32_t init_caps[NUM_SLOTS];
    for (int i = 0; i < NUM_SLOTS; i++) init_caps[i] = -1;
    int matched = 0;

    add_thread(prog, &clist, visited, gen++, 0, init_caps, start_pos, input_len, &steps);

    for (size_t pos = start_pos; pos <= input_len; pos++) {
        uint8_t c = (pos < input_len) ? (uint8_t)input[pos] : 0;
        nlist.len = 0;
        uint32_t step_gen = gen++;

        for (uint32_t i = 0; i < clist.len; i++) {
            steps++;
            Thread *t = &clist.items[i];
            const Inst *in = &prog->insts[t->pc];

            if (in->op == OP_MATCH) {
                copy_caps(caps, t->caps);
                matched = 1;
                /* Leftmost-first priority: stop processing lower-priority threads at this position */
                break;
            }
            if (pos == input_len) continue;

            int ok = 0;
            if (in->op == OP_CHAR) ok = (c == in->ch);
            else if (in->op == OP_ANY) ok = (c != '\n');
            else if (in->op == OP_CLASS) ok = class_matches(in->cclass, c);

            if (ok) {
                add_thread(prog, &nlist, visited, step_gen, t->pc + 1, t->caps, pos + 1, input_len, &steps);
            }
        }

        /* Unanchored search: spawn new start thread at next position while no match found yet */
        if (!anchored && !matched && pos < input_len) {
            add_thread(prog, &nlist, visited, step_gen, 0, init_caps, pos + 1, input_len, &steps);
        }

        ThreadList tmp = clist;
        clist = nlist;
        nlist = tmp;

        if (clist.len == 0) break;
    }

    glorp_free(clist.items);
    glorp_free(nlist.items);
    glorp_free(visited);
    if (steps_out) *steps_out = steps;
    return matched;
}
