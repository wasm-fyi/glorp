#include "joy_prog.h"
#include "glorp_shim.h"
#include "xxhash.h"

void joy_init(JoyBuilder *jb, JoyNode *nbuf, int32_t *ibuf) {
    jb->nodes = nbuf;
    jb->indices = ibuf;
    jb->n_nodes = 0;
    jb->n_idx = 0;
}

int32_t joy_int(JoyBuilder *jb, int32_t v) {
    int32_t id = jb->n_nodes++;
    jb->nodes[id] = (JoyNode){ JK_INT, v, 0 };
    return id;
}

int32_t joy_op(JoyBuilder *jb, int32_t op) {
    int32_t id = jb->n_nodes++;
    jb->nodes[id] = (JoyNode){ JK_OP, op, 0 };
    return id;
}

int32_t joy_quote(JoyBuilder *jb, const int32_t *items, int32_t count) {
    int32_t start = jb->n_idx;
    for (int32_t i = 0; i < count; i++) {
        jb->indices[jb->n_idx++] = items[i];
    }
    int32_t id = jb->n_nodes++;
    jb->nodes[id] = (JoyNode){ JK_QUOTE, start, count };
    return id;
}

uint32_t benchmark(void) {
    glorp_heap_reset();

    JoyNode *nodes = (JoyNode *)glorp_malloc(sizeof(JoyNode) * 512);
    int32_t *idxs  = (int32_t *)glorp_malloc(sizeof(int32_t) * 1024);
    JoyBuilder jb;
    uint64_t acc = 0x4A4F59434F4D42ULL;
    uint32_t fail = 0;

    /* 1. Factorial(12) via `linrec`: 12 [dup 0 =] [pop 1] [dup 1 -] [*] linrec */
    {
        joy_init(&jb, nodes, idxs);
        int32_t p[]  = { joy_op(&jb, J_DUP), joy_int(&jb, 0), joy_op(&jb, J_EQ) };
        int32_t t[]  = { joy_op(&jb, J_POP), joy_int(&jb, 1) };
        int32_t r1[] = { joy_op(&jb, J_DUP), joy_int(&jb, 1), joy_op(&jb, J_SUB) };
        int32_t r2[] = { joy_op(&jb, J_MUL) };
        int32_t root[] = {
            joy_int(&jb, 12),
            joy_quote(&jb, p, 3),
            joy_quote(&jb, t, 2),
            joy_quote(&jb, r1, 3),
            joy_quote(&jb, r2, 1),
            joy_op(&jb, J_LINREC)
        };
        int32_t qroot = joy_quote(&jb, root, 6);
        int64_t top = 0;
        uint64_t h = joy_run_program(jb.nodes, jb.indices, jb.nodes[qroot].a, jb.nodes[qroot].b, &top);
        if (top != 479001600LL) fail |= (1u << 0);
        acc = XXH64(&h, sizeof(h), acc ^ (uint64_t)top);
    }

    /* 2. Fibonacci(15) via `binrec`: 15 [dup 2 <] [] [dup 1 - swap 2 -] [+] binrec */
    {
        joy_init(&jb, nodes, idxs);
        int32_t p[]  = { joy_op(&jb, J_DUP), joy_int(&jb, 2), joy_op(&jb, J_LT) };
        int32_t t[]  = { 0 };
        int32_t r1[] = { joy_op(&jb, J_DUP), joy_int(&jb, 1), joy_op(&jb, J_SUB),
                         joy_op(&jb, J_SWAP), joy_int(&jb, 2), joy_op(&jb, J_SUB) };
        int32_t r2[] = { joy_op(&jb, J_ADD) };
        int32_t root[] = {
            joy_int(&jb, 15),
            joy_quote(&jb, p, 3),
            joy_quote(&jb, t, 0),
            joy_quote(&jb, r1, 6),
            joy_quote(&jb, r2, 1),
            joy_op(&jb, J_BINREC)
        };
        int32_t qroot = joy_quote(&jb, root, 6);
        int64_t top = 0;
        uint64_t h = joy_run_program(jb.nodes, jb.indices, jb.nodes[qroot].a, jb.nodes[qroot].b, &top);
        if (top != 610LL) fail |= (1u << 1);
        acc = XXH64(&h, sizeof(h), acc ^ (uint64_t)top);
    }

    /* 3. Quicksort on WasmGC quoted list via `binrec` + `split` + `enconcat` + `fold`:
     *    [19 3 14 7 1 18 8 2 16 6 11 4 15 5 12 9 10 13 17 0]
     *    [small] [] [uncons [>] split] [enconcat] binrec
     *    Verify sorted via `size` and alternating weighted fold! */
    {
        joy_init(&jb, nodes, idxs);
        const int32_t raw[20] = {19,3,14,7,1,18,8,2,16,6,11,4,15,5,12,9,10,13,17,0};
        int32_t lst[20];
        for (int i = 0; i < 20; i++) lst[i] = joy_int(&jb, raw[i]);

        /* Note: `[>] split` gets `pivot` below item, so `[> ]` tests `pivot > item` -> puts smaller items in true list! */
        /* Wait: in Joy `split`, `sub_st = push(rest, item)` then eval `[>]` -> stack is `[rest, pivot, item]` -> `pivot > item` is true when `item < pivot`! */
        /* Let's check: `do_binrec` pushes `s1` (true_list) then `s2` (false_list) onto `[rest, pivot]`, then `enconcat` pops `q2=false_list`, `q1=true_list`, `a=pivot` -> `true_list ++ [pivot] ++ false_list`! */
        /* So `[>] split` puts items < pivot in `true_list` (`q1`) and items >= pivot in `false_list` (`q2`) -> ascending sort! */
        int32_t p[]   = { joy_op(&jb, J_SMALL) };
        int32_t t[]   = { 0 };
        int32_t cmp[] = { joy_op(&jb, J_GT) };
        int32_t r1[]  = { joy_op(&jb, J_UNCONS), joy_quote(&jb, cmp, 1), joy_op(&jb, J_SPLIT) };
        int32_t r2[]  = { joy_op(&jb, J_ENCONCAT) };
        int32_t fld[] = { joy_op(&jb, J_SWAP), joy_int(&jb, 31), joy_op(&jb, J_MUL), joy_op(&jb, J_ADD) };
        int32_t root[] = {
            joy_quote(&jb, lst, 20),
            joy_quote(&jb, p, 1),
            joy_quote(&jb, t, 0),
            joy_quote(&jb, r1, 3),
            joy_quote(&jb, r2, 1),
            joy_op(&jb, J_BINREC),
            joy_int(&jb, 0),
            joy_quote(&jb, fld, 4),
            joy_op(&jb, J_FOLD)
        };
        int32_t qroot = joy_quote(&jb, root, 9);
        int64_t top = 0;
        uint64_t h = joy_run_program(jb.nodes, jb.indices, jb.nodes[qroot].a, jb.nodes[qroot].b, &top);
        /* Expected weighted fold over 0..19: acc = acc * 31 + i */
        int64_t exp = 0;
        for (int i = 0; i < 20; i++) exp = exp * 31 + i;
        if (top != exp) fail |= (1u << 2);
        acc = XXH64(&h, sizeof(h), acc ^ (uint64_t)top);
    }

    /* 4. Higher-order `map` / `filter` / `fold` / `dip` / `ifte` pipeline:
     *    [1..10] [dup *] map [15 >] filter 0 [+] fold -> 371 */
    {
        joy_init(&jb, nodes, idxs);
        int32_t lst[10];
        for (int i = 0; i < 10; i++) lst[i] = joy_int(&jb, i + 1);
        int32_t sq[]  = { joy_op(&jb, J_DUP), joy_op(&jb, J_MUL) };
        int32_t gt[]  = { joy_int(&jb, 15), joy_op(&jb, J_GT) };
        int32_t add[] = { joy_op(&jb, J_ADD) };
        int32_t cond[] = { joy_int(&jb, 371), joy_op(&jb, J_EQ) };
        int32_t thn[]  = { joy_int(&jb, 1000), joy_op(&jb, J_ADD) };
        int32_t els[]  = { joy_int(&jb, -1) };
        int32_t dp[]   = { joy_int(&jb, 5), joy_op(&jb, J_ADD) };
        int32_t root[] = {
            joy_quote(&jb, lst, 10),
            joy_quote(&jb, sq, 2),
            joy_op(&jb, J_MAP),
            joy_quote(&jb, gt, 2),
            joy_op(&jb, J_FILTER),
            joy_int(&jb, 0),
            joy_quote(&jb, add, 1),
            joy_op(&jb, J_FOLD),
            joy_op(&jb, J_DUP),
            joy_quote(&jb, cond, 2),
            joy_quote(&jb, thn, 2),
            joy_quote(&jb, els, 1),
            joy_op(&jb, J_IFTE),
            joy_quote(&jb, dp, 2),
            joy_op(&jb, J_DIP),
            joy_op(&jb, J_ADD)
        };
        /* Wait: trace `ifte` + `dip`:
         * fold -> [371]
         * dup -> [371, 371]
         * [371 =] [1000 +] [-1] ifte -> [1371] (Wait: `cond` pops 371, leaves true, ifte runs `thn` on [371] -> [1371]!)
         *Wait: before `ifte` we had [371, 371], `ifte` runs `thn` on [371, 371] -> [371, 1371]!
         * Then `[5 +] dip` runs `5 +` on `[371]` -> `[376, 1371]`, then `+` -> `1747`! */
        int32_t qroot = joy_quote(&jb, root, 16);
        int64_t top = 0;
        uint64_t h = joy_run_program(jb.nodes, jb.indices, jb.nodes[qroot].a, jb.nodes[qroot].b, &top);
        if (top != 1747LL) fail |= (1u << 3);
        acc = XXH64(&h, sizeof(h), acc ^ (uint64_t)top);
    }

    if (fail != 0) return 0xBAD00000u | fail;
    return (uint32_t)(acc ^ (acc >> 32));
}
