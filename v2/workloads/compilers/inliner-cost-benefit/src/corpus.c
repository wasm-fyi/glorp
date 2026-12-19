#include "ir.h"

/* Program 0: Mode-flag dispatcher where constant mode specializes callee & prunes branches */
static void build_dispatcher_prog(Module *m, int seed) {
    mod_init(m);
    int fn_disp = mod_new_func(m, 3, false);
    Function *fd = &m->funcs[fn_disp];
    int db0 = fn_new_block(fd);
    int db1 = fn_new_block(fd);
    int db2 = fn_new_block(fd);
    int db3 = fn_new_block(fd);
    int dbM = fn_new_block(fd);

    int mode = fn_new_val(fd), x = fn_new_val(fd), y = fn_new_val(fd);
    int c0 = fn_new_val(fd), c1 = fn_new_val(fd), cK = fn_new_val(fd);
    int is0 = fn_new_val(fd), is1 = fn_new_val(fd);
    int r0a = fn_new_val(fd), r0b = fn_new_val(fd);
    int r1a = fn_new_val(fd), r1b = fn_new_val(fd);
    int r2a = fn_new_val(fd), r2b = fn_new_val(fd);

    fn_emit(fd, db0, OP_ARG, mode, -1, -1, -1, -1, 0, 0, 0, 0);
    fn_emit(fd, db0, OP_ARG, x, -1, -1, -1, -1, 1, 0, 0, 0);
    fn_emit(fd, db0, OP_ARG, y, -1, -1, -1, -1, 2, 0, 0, 0);
    fn_emit(fd, db0, OP_CONST, c0, -1, -1, -1, -1, 0, 0, 0, 0);
    fn_emit(fd, db0, OP_CONST, c1, -1, -1, -1, -1, 1, 0, 0, 0);
    fn_emit(fd, db0, OP_CONST, cK, -1, -1, -1, -1, (seed & 15) + 5, 0, 0, (int8_t)((seed & 7) - 4));
    fn_emit(fd, db0, OP_SEQ, is0, mode, c0, -1, -1, 0, 0, 0, 0);
    fn_emit(fd, db0, OP_BRCOND, -1, is0, -1, -1, -1, db1, db2, 0, 0);

    fn_emit(fd, db1, OP_ADD, r0a, x, y, -1, -1, 0, 0, 0, 0);
    fn_emit(fd, db1, OP_MUL, r0b, r0a, cK, -1, -1, 0, 0, 0, 0);
    fn_emit(fd, db1, OP_RET, -1, r0b, -1, -1, -1, 0, 0, 0, 0);

    fn_emit(fd, db2, OP_SEQ, is1, mode, c1, -1, -1, 0, 0, 0, 0);
    fn_emit(fd, db2, OP_BRCOND, -1, is1, -1, -1, -1, db3, dbM, 0, 0);

    fn_emit(fd, db3, OP_SUB, r1a, x, y, -1, -1, 0, 0, 0, 0);
    fn_emit(fd, db3, OP_XOR, r1b, r1a, cK, -1, -1, 0, 0, 0, 0);
    fn_emit(fd, db3, OP_RET, -1, r1b, -1, -1, -1, 0, 0, 0, 0);

    fn_emit(fd, dbM, OP_OR, r2a, x, y, -1, -1, 0, 0, 0, 0);
    fn_emit(fd, dbM, OP_ADD, r2b, r2a, cK, -1, -1, 0, 0, 0, 0);
    fn_emit(fd, dbM, OP_RET, -1, r2b, -1, -1, -1, 0, 0, 0, 0);

    /* Exported entry calling fn_disp with constant modes 0, 1 */
    int fn_main = mod_new_func(m, 3, true);
    Function *fm = &m->funcs[fn_main];
    int mb0 = fn_new_block(fm);
    int a0 = fn_new_val(fm), a1 = fn_new_val(fm), a2 = fn_new_val(fm);
    int k0 = fn_new_val(fm), k1 = fn_new_val(fm);
    int call0 = fn_new_val(fm), call1 = fn_new_val(fm), sum = fn_new_val(fm);

    fn_emit(fm, mb0, OP_ARG, a0, -1, -1, -1, -1, 0, 0, 0, 0);
    fn_emit(fm, mb0, OP_ARG, a1, -1, -1, -1, -1, 1, 0, 0, 0);
    fn_emit(fm, mb0, OP_ARG, a2, -1, -1, -1, -1, 2, 0, 0, 0);
    fn_emit(fm, mb0, OP_CONST, k0, -1, -1, -1, -1, 0, 0, 0, 0);
    fn_emit(fm, mb0, OP_CONST, k1, -1, -1, -1, -1, 1, 0, 0, 0);
    fn_emit(fm, mb0, OP_CALL, call0, k0, a0, a1, -1, fn_disp, 3, 12, 0);
    fn_emit(fm, mb0, OP_CALL, call1, k1, a1, a2, -1, fn_disp, 3, 10, 0);
    fn_emit(fm, mb0, OP_ADD, sum, call0, call1, -1, -1, 0, 0, 0, 0);
    fn_emit(fm, mb0, OP_RET, -1, sum, -1, -1, -1, 0, 0, 0, 0);
}

/* Program 1: Single-caller helper chain (negative net bloat) */
static void build_single_caller_chain(Module *m, int seed) {
    mod_init(m);
    int f_leaf = mod_new_func(m, 2, false);
    Function *fl = &m->funcs[f_leaf];
    int lb = fn_new_block(fl);
    int lx = fn_new_val(fl), ly = fn_new_val(fl), lc = fn_new_val(fl);
    int lr0 = fn_new_val(fl), lr1 = fn_new_val(fl);
    fn_emit(fl, lb, OP_ARG, lx, -1, -1, -1, -1, 0, 0, 0, 0);
    fn_emit(fl, lb, OP_ARG, ly, -1, -1, -1, -1, 1, 0, 0, 0);
    fn_emit(fl, lb, OP_CONST, lc, -1, -1, -1, -1, (seed & 31) + 3, 0, 0, (int8_t)-3);
    fn_emit(fl, lb, OP_XOR, lr0, lx, ly, -1, -1, 0, 0, 0, 0);
    fn_emit(fl, lb, OP_ADD, lr1, lr0, lc, -1, -1, 0, 0, 0, 0);
    fn_emit(fl, lb, OP_RET, -1, lr1, -1, -1, -1, 0, 0, 0, 0);

    int f_mid = mod_new_func(m, 2, false);
    Function *fmid = &m->funcs[f_mid];
    int mb = fn_new_block(fmid);
    int mx = fn_new_val(fmid), my = fn_new_val(fmid), mc = fn_new_val(fmid);
    int mr0 = fn_new_val(fmid), mr1 = fn_new_val(fmid);
    fn_emit(fmid, mb, OP_ARG, mx, -1, -1, -1, -1, 0, 0, 0, 0);
    fn_emit(fmid, mb, OP_ARG, my, -1, -1, -1, -1, 1, 0, 0, 0);
    fn_emit(fmid, mb, OP_CONST, mc, -1, -1, -1, -1, 7, 0, 0, 2);
    fn_emit(fmid, mb, OP_CALL, mr0, mx, my, -1, -1, f_leaf, 2, 8, 0);
    fn_emit(fmid, mb, OP_MUL, mr1, mr0, mc, -1, -1, 0, 0, 0, 0);
    fn_emit(fmid, mb, OP_RET, -1, mr1, -1, -1, -1, 0, 0, 0, 0);

    int f_top = mod_new_func(m, 3, true);
    Function *ft = &m->funcs[f_top];
    int tb = fn_new_block(ft);
    int tx = fn_new_val(ft), ty = fn_new_val(ft), tz = fn_new_val(ft);
    int tr0 = fn_new_val(ft), tr1 = fn_new_val(ft);
    fn_emit(ft, tb, OP_ARG, tx, -1, -1, -1, -1, 0, 0, 0, 0);
    fn_emit(ft, tb, OP_ARG, ty, -1, -1, -1, -1, 1, 0, 0, 0);
    fn_emit(ft, tb, OP_ARG, tz, -1, -1, -1, -1, 2, 0, 0, 0);
    fn_emit(ft, tb, OP_CALL, tr0, tx, ty, -1, -1, f_mid, 2, 8, 0);
    fn_emit(ft, tb, OP_ADD, tr1, tr0, tz, -1, -1, 0, 0, 0, 0);
    fn_emit(ft, tb, OP_RET, -1, tr1, -1, -1, -1, 0, 0, 0, 0);
}

/* Program 2: Recursive countdown + small helper (must NOT infinitely inline recursive edge) */
static void build_recursive_prog(Module *m, int seed) {
    mod_init(m);
    int f_mix = mod_new_func(m, 2, false);
    Function *fm = &m->funcs[f_mix];
    int mb = fn_new_block(fm);
    int mx = fn_new_val(fm), my = fn_new_val(fm), mk = fn_new_val(fm);
    int mr0 = fn_new_val(fm), mr1 = fn_new_val(fm);
    fn_emit(fm, mb, OP_ARG, mx, -1, -1, -1, -1, 0, 0, 0, 0);
    fn_emit(fm, mb, OP_ARG, my, -1, -1, -1, -1, 1, 0, 0, 0);
    fn_emit(fm, mb, OP_CONST, mk, -1, -1, -1, -1, (seed & 7) + 11, 0, 0, -5);
    fn_emit(fm, mb, OP_ADD, mr0, mx, my, -1, -1, 0, 0, 0, 0);
    fn_emit(fm, mb, OP_XOR, mr1, mr0, mk, -1, -1, 0, 0, 0, 0);
    fn_emit(fm, mb, OP_RET, -1, mr1, -1, -1, -1, 0, 0, 0, 0);

    int f_rec = mod_new_func(m, 2, false);
    Function *fr = &m->funcs[f_rec];
    int rb0 = fn_new_block(fr);
    int rbBase = fn_new_block(fr);
    int rbStep = fn_new_block(fr);
    int rn0 = fn_new_val(fr), rn = fn_new_val(fr), racc = fn_new_val(fr);
    int rc1 = fn_new_val(fr), rmask = fn_new_val(fr);
    int rcond = fn_new_val(fr), rn1 = fn_new_val(fr), rnext = fn_new_val(fr), rsub = fn_new_val(fr);
    fn_emit(fr, rb0, OP_ARG, rn0, -1, -1, -1, -1, 0, 0, 0, 0);
    fn_emit(fr, rb0, OP_ARG, racc, -1, -1, -1, -1, 1, 0, 0, 0);
    fn_emit(fr, rb0, OP_CONST, rmask, -1, -1, -1, -1, 3, 0, 0, 0);
    fn_emit(fr, rb0, OP_AND, rn, rn0, rmask, -1, -1, 0, 0, 0, 0);
    fn_emit(fr, rb0, OP_CONST, rc1, -1, -1, -1, -1, 1, 0, 0, 0);
    fn_emit(fr, rb0, OP_SLT, rcond, rn, rc1, -1, -1, 0, 0, 0, 0);
    fn_emit(fr, rb0, OP_BRCOND, -1, rcond, -1, -1, -1, rbBase, rbStep, 0, 0);
    fn_emit(fr, rbBase, OP_RET, -1, racc, -1, -1, -1, 0, 0, 0, 0);
    fn_emit(fr, rbStep, OP_SUB, rn1, rn, rc1, -1, -1, 0, 0, 0, 0);
    fn_emit(fr, rbStep, OP_CALL, rnext, rn, racc, -1, -1, f_mix, 2, 16, 0);
    fn_emit(fr, rbStep, OP_CALL, rsub, rn1, rnext, -1, -1, f_rec, 2, 8, 0);
    fn_emit(fr, rbStep, OP_RET, -1, rsub, -1, -1, -1, 0, 0, 0, 0);

    int f_main = mod_new_func(m, 3, true);
    Function *fmain = &m->funcs[f_main];
    int b0 = fn_new_block(fmain);
    int a0 = fn_new_val(fmain), a1 = fn_new_val(fmain), r = fn_new_val(fmain);
    fn_emit(fmain, b0, OP_ARG, a0, -1, -1, -1, -1, 0, 0, 0, 0);
    fn_emit(fmain, b0, OP_ARG, a1, -1, -1, -1, -1, 1, 0, 0, 0);
    fn_emit(fmain, b0, OP_CALL, r, a0, a1, -1, -1, f_rec, 2, 4, 0);
    fn_emit(fmain, b0, OP_RET, -1, r, -1, -1, -1, 0, 0, 0, 0);
}

/* Program 3: Heavy multi-caller cold kernel -> rejected under tight -Os budget, accepted when loose */
static void build_cold_bloat_prog(Module *m, int seed) {
    mod_init(m);
    int f_big = mod_new_func(m, 3, false);
    Function *fb = &m->funcs[f_big];
    int b0 = fn_new_block(fb);
    int x = fn_new_val(fb), y = fn_new_val(fb), z = fn_new_val(fb);
    int c = fn_new_val(fb), acc = fn_new_val(fb);
    fn_emit(fb, b0, OP_ARG, x, -1, -1, -1, -1, 0, 0, 0, 0);
    fn_emit(fb, b0, OP_ARG, y, -1, -1, -1, -1, 1, 0, 0, 0);
    fn_emit(fb, b0, OP_ARG, z, -1, -1, -1, -1, 2, 0, 0, 0);
    fn_emit(fb, b0, OP_CONST, c, -1, -1, -1, -1, (seed & 15) + 17, 0, 0, -7);
    fn_emit(fb, b0, OP_ADD, acc, x, y, -1, -1, 0, 0, 0, 0);
    for (int k = 0; k < 18; k++) {
        int t = fn_new_val(fb);
        uint8_t op = (k & 1) ? OP_XOR : OP_ADD;
        fn_emit(fb, b0, op, t, acc, (k % 3 == 0) ? z : c, -1, -1, 0, 0, 0, 0);
        acc = t;
    }
    fn_emit(fb, b0, OP_RET, -1, acc, -1, -1, -1, 0, 0, 0, 0);

    int f_main = mod_new_func(m, 3, true);
    Function *fm = &m->funcs[f_main];
    int mb = fn_new_block(fm);
    int a0 = fn_new_val(fm), a1 = fn_new_val(fm), a2 = fn_new_val(fm);
    int r0 = fn_new_val(fm), r1 = fn_new_val(fm), r2 = fn_new_val(fm);
    int s0 = fn_new_val(fm), s1 = fn_new_val(fm);
    fn_emit(fm, mb, OP_ARG, a0, -1, -1, -1, -1, 0, 0, 0, 0);
    fn_emit(fm, mb, OP_ARG, a1, -1, -1, -1, -1, 1, 0, 0, 0);
    fn_emit(fm, mb, OP_ARG, a2, -1, -1, -1, -1, 2, 0, 0, 0);
    fn_emit(fm, mb, OP_CALL, r0, a0, a1, a2, -1, f_big, 3, 1, 0);
    fn_emit(fm, mb, OP_CALL, r1, a1, a2, a0, -1, f_big, 3, 1, 0);
    fn_emit(fm, mb, OP_CALL, r2, a2, a0, a1, -1, f_big, 3, 1, 0);
    fn_emit(fm, mb, OP_ADD, s0, r0, r1, -1, -1, 0, 0, 0, 0);
    fn_emit(fm, mb, OP_XOR, s1, s0, r2, -1, -1, 0, 0, 0, 0);
    fn_emit(fm, mb, OP_RET, -1, s1, -1, -1, -1, 0, 0, 0, 0);
}

void build_corpus_program(Module *m, int kind, int seed) {
    switch (kind % 4) {
        case 0: build_dispatcher_prog(m, seed); break;
        case 1: build_single_caller_chain(m, seed); break;
        case 2: build_recursive_prog(m, seed); break;
        default: build_cold_bloat_prog(m, seed); break;
    }
}
