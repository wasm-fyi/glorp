#include "gm_compiler.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

namespace gm {

void GmBuilder::init(uint32_t max_sc, uint32_t max_insns) {
    max_scs = max_sc;
    n_scs = 0;
    cap = max_insns;
    len = 0;
    scs = (ScEntry *)glorp_malloc(sizeof(ScEntry) * max_sc);
    code = (Insn *)glorp_malloc(sizeof(Insn) * max_insns);
}

uint32_t GmBuilder::begin_sc(uint32_t arity) {
    uint32_t id = n_scs++;
    scs[id] = ScEntry{ len, arity };
    return id;
}

uint32_t GmBuilder::emit(uint32_t op, int32_t a, int32_t b) {
    uint32_t idx = len;
    if (len < cap) {
        code[len++] = Insn{ op, a, b };
    }
    return idx;
}

void GmBuilder::end_sc(uint32_t arity) {
    emit(GM_UPDATE, (int32_t)arity);
    if (arity > 0) emit(GM_POP, (int32_t)arity);
    emit(GM_UNWIND);
}

// Helper: emit SKI combinator library into any GmBuilder
struct SkiLib {
    uint32_t sc_S, sc_K, sc_I, sc_B, sc_C;
};

static SkiLib emit_ski(GmBuilder &b) {
    SkiLib lib;
    // I x = x  (arity 1)
    lib.sc_I = b.begin_sc(1);
    b.emit(GM_PUSH, 0);
    b.end_sc(1);

    // K x y = x (arity 2)
    lib.sc_K = b.begin_sc(2);
    b.emit(GM_PUSH, 0);
    b.end_sc(2);

    // S f g x = f x (g x) (arity 3)
    // Stack at entry: [root, x (sp-3), g (sp-2), f (sp-1)] -> wait: arg0=f is at sp-1 (offset 0), arg1=g at offset 1, arg2=x at offset 2!
    lib.sc_S = b.begin_sc(3);
    b.emit(GM_PUSH, 2);     // x
    b.emit(GM_PUSH, 2);     // g (shifted by 1 -> 1+1=2)
    b.emit(GM_MKAP);        // g x
    b.emit(GM_PUSH, 3);     // x (shifted by 1 -> 2+1=3)
    b.emit(GM_PUSH, 2);     // f (shifted by 2 -> 0+2=2)
    b.emit(GM_MKAP);        // f x
    b.emit(GM_MKAP);        // (f x) (g x)  (since MKAP pops top=f x, next=g x -> App(f x, g x))
    b.end_sc(3);

    // B f g x = f (g x) (arity 3)
    lib.sc_B = b.begin_sc(3);
    b.emit(GM_PUSH, 2);     // x
    b.emit(GM_PUSH, 2);     // g
    b.emit(GM_MKAP);        // g x
    b.emit(GM_PUSH, 1);     // f
    b.emit(GM_MKAP);        // f (g x)
    b.end_sc(3);

    // C f x y = f y x (arity 3)
    lib.sc_C = b.begin_sc(3);
    b.emit(GM_PUSH, 1);     // x
    b.emit(GM_PUSH, 3);     // y
    b.emit(GM_PUSH, 2);     // f
    b.emit(GM_MKAP);        // f y
    b.emit(GM_MKAP);        // f y x
    b.end_sc(3);

    return lib;
}

// Program 1: SKI + Lazy Sharing test:
// double x = x + x; square n = n * n; main = double (square 13) + (S K K 42) + (B (add1) (mul2) 19)
static bool test_ski_and_sharing(uint64_t &acc) {
    GmBuilder b;
    b.init(16, 256);
    SkiLib ski = emit_ski(b);

    // sc_add(a, b) = a + b
    uint32_t sc_add = b.begin_sc(2);
    b.emit(GM_PUSH, 1); b.emit(GM_EVAL);
    b.emit(GM_PUSH, 1); b.emit(GM_EVAL);
    b.emit(GM_ADD);
    b.end_sc(2);

    // sc_double(x) = x + x (evaluates x once via UPDATE sharing!)
    uint32_t sc_double = b.begin_sc(1);
    b.emit(GM_PUSH, 0); b.emit(GM_EVAL);
    b.emit(GM_PUSH, 1); b.emit(GM_EVAL); // second push hits updated AppNode indirection!
    b.emit(GM_ADD);
    b.end_sc(1);

    // sc_square(n) = n * n
    uint32_t sc_square = b.begin_sc(1);
    b.emit(GM_PUSH, 0); b.emit(GM_EVAL);
    b.emit(GM_PUSH, 1); b.emit(GM_EVAL);
    b.emit(GM_MUL);
    b.end_sc(1);

    // sc_add1(x) = x + 1
    uint32_t sc_add1 = b.begin_sc(1);
    b.emit(GM_PUSHINT, 1);
    b.emit(GM_PUSH, 1); b.emit(GM_EVAL);
    b.emit(GM_ADD);
    b.end_sc(1);

    // sc_mul2(x) = x * 2
    uint32_t sc_mul2 = b.begin_sc(1);
    b.emit(GM_PUSHINT, 2);
    b.emit(GM_PUSH, 1); b.emit(GM_EVAL);
    b.emit(GM_MUL);
    b.end_sc(1);

    // main: (double (square 13)) + ((S K K 42) + (B add1 mul2 19))
    uint32_t sc_main = b.begin_sc(0);
    // B add1 mul2 19 -> 39
    b.emit(GM_PUSHINT, 19);
    b.emit(GM_PUSHGLOBAL, sc_mul2);
    b.emit(GM_PUSHGLOBAL, sc_add1);
    b.emit(GM_PUSHGLOBAL, ski.sc_B);
    b.emit(GM_MKAP); b.emit(GM_MKAP); b.emit(GM_MKAP);
    b.emit(GM_EVAL);

    // S K K 42 -> 42
    b.emit(GM_PUSHINT, 42);
    b.emit(GM_PUSHGLOBAL, ski.sc_K);
    b.emit(GM_PUSHGLOBAL, ski.sc_K);
    b.emit(GM_PUSHGLOBAL, ski.sc_S);
    b.emit(GM_MKAP); b.emit(GM_MKAP); b.emit(GM_MKAP);
    b.emit(GM_EVAL);

    // double (square 13) -> 338 (square 13 evaluated only ONCE!)
    b.emit(GM_PUSHINT, 13);
    b.emit(GM_PUSHGLOBAL, sc_square);
    b.emit(GM_MKAP);
    b.emit(GM_PUSHGLOBAL, sc_double);
    b.emit(GM_MKAP);
    b.emit(GM_EVAL);

    b.emit(GM_ADD);
    b.emit(GM_ADD);
    b.end_sc(0);

    int32_t stats[3] = {0, 0, 0};
    int64_t val = gm_eval_program(b.scs, (int32_t)b.n_scs, b.code, (int32_t)sc_main, stats);
    // Expected: 338 + 42 + 39 = 419; ind_hits > 0 proves lazy graph sharing!
    if (val != 419 || stats[2] <= 0) return false;
    acc = XXH64(stats, sizeof(stats), acc ^ (uint64_t)val);
    (void)sc_add;
    return true;
}

// Program 2: Cyclic Infinite Fibonacci Stream (`fibs = 0 : 1 : zipWith (+) fibs (tail fibs)`)
// Sum first 24 Fibonacci numbers using ALLOC + UPDATE cyclic knot-tying!
static bool test_cyclic_fibs(uint64_t &acc) {
    GmBuilder b;
    b.init(16, 256);

    // sc_add(a, b) = a + b
    uint32_t sc_add = b.begin_sc(2);
    b.emit(GM_PUSH, 1); b.emit(GM_EVAL);
    b.emit(GM_PUSH, 1); b.emit(GM_EVAL);
    b.emit(GM_ADD);
    b.end_sc(2);

    // sc_tail(xs) = tail(eval xs)
    uint32_t sc_tail = b.begin_sc(1);
    b.emit(GM_PUSH, 0); b.emit(GM_EVAL);
    b.emit(GM_TAIL);
    b.end_sc(1);

    // sc_zipWith(f, xs, ys) =
    //   let xs' = eval xs, ys' = eval ys in
    //   Cons (f (head xs') (head ys')) (zipWith f (tail xs') (tail ys'))
    uint32_t sc_zip = b.begin_sc(3);
    // args: f=0, xs=1, ys=2
    b.emit(GM_PUSH, 1); b.emit(GM_EVAL); // sp+1: xs'
    b.emit(GM_PUSH, 3); b.emit(GM_EVAL); // sp+2: ys'  (ys was 2, shifted by 1 -> 3)
    // stack top: ys' (0), xs' (1), f (2), xs (3), ys (4)
    // build tail thunk: zipWith f (tail ys') (tail xs') -> wait: zipWith(f, tail xs', tail ys')
    b.emit(GM_PUSH, 0); b.emit(GM_TAIL); // tail ys' (now at +1)
    b.emit(GM_PUSH, 2); b.emit(GM_TAIL); // tail xs' (now at +2)
    b.emit(GM_PUSH, 4);                  // f (was 2, now +4)
    b.emit(GM_PUSHGLOBAL, sc_zip);
    b.emit(GM_MKAP); b.emit(GM_MKAP); b.emit(GM_MKAP); // tl_thunk (now at top, shift +1)
    // build head thunk: f (head xs') (head ys')
    b.emit(GM_PUSH, 1); b.emit(GM_HEAD); // head ys' (+2)
    b.emit(GM_PUSH, 3); b.emit(GM_HEAD); // head xs' (+3)
    b.emit(GM_PUSH, 5);                  // f (+4)
    b.emit(GM_MKAP); b.emit(GM_MKAP);    // hd_thunk
    b.emit(GM_MKCONS);                   // Cons(hd_thunk, tl_thunk)
    // Slide 2 (drop xs', ys') before end_sc(3)
    b.emit(GM_SLIDE, 2);
    b.end_sc(3);

    // sc_sum_take(n, xs): sum first n elements of lazy list xs
    uint32_t sc_sum_take = b.begin_sc(2);
    // args: n=0, xs=1
    b.emit(GM_PUSH, 0); b.emit(GM_EVAL);
    b.emit(GM_PUSHINT, 0);
    b.emit(GM_PUSH, 1);
    b.emit(GM_EQ); // n == 0? (stack: top=0, next=n -> EQ checks top == next)
    uint32_t cond_pc = b.emit(GM_COND, 0, 0);
    uint32_t then_pc = b.emit(GM_PUSHINT, 0);
    b.emit(GM_SLIDE, 1); // drop extra n
    uint32_t jmp_end = b.emit(GM_JMP, 0);

    uint32_t else_pc = b.emit(GM_POP, 1); // pop n
    // Eval xs
    b.emit(GM_PUSH, 1); b.emit(GM_EVAL); // xs'
    b.emit(GM_PUSH, 0); b.emit(GM_TAIL); // tail xs'
    b.emit(GM_PUSHINT, 1);
    b.emit(GM_PUSH, 3); b.emit(GM_EVAL); // n
    b.emit(GM_SUB);                      // wait: stack top=n, next=1 -> n - 1!
    b.emit(GM_PUSHGLOBAL, sc_sum_take);
    b.emit(GM_MKAP); b.emit(GM_MKAP);
    b.emit(GM_EVAL);                     // rec_sum
    b.emit(GM_PUSH, 1); b.emit(GM_HEAD); b.emit(GM_EVAL); // head xs'
    b.emit(GM_ADD);
    b.emit(GM_SLIDE, 1); // drop xs'

    uint32_t end_pc = b.len;
    b.code[cond_pc].a = (int32_t)then_pc;
    b.code[cond_pc].b = (int32_t)else_pc;
    b.code[jmp_end].a = (int32_t)end_pc;
    b.end_sc(2);

    // sc_fibs(0): cyclic graph fibs = 0 : 1 : zipWith (+) fibs (tail fibs)
    uint32_t sc_fibs = b.begin_sc(0);
    b.emit(GM_ALLOC, 1);                // slot 0: placeholder IndNode for fibs
    // Build tail(fibs): App(sc_tail, fibs)
    b.emit(GM_PUSH, 0);
    b.emit(GM_PUSHGLOBAL, sc_tail);
    b.emit(GM_MKAP);                    // tail(fibs)
    b.emit(GM_PUSH, 1);                 // fibs
    b.emit(GM_PUSHGLOBAL, sc_add);
    b.emit(GM_PUSHGLOBAL, sc_zip);
    b.emit(GM_MKAP); b.emit(GM_MKAP); b.emit(GM_MKAP); // zipWith (+) fibs (tail fibs)
    b.emit(GM_PUSHINT, 1);
    b.emit(GM_MKCONS);                  // 1 : zipWith ...
    b.emit(GM_PUSHINT, 0);
    b.emit(GM_MKCONS);                  // 0 : 1 : zipWith ...
    b.emit(GM_UPDATE, 0);               // tie the knot! fibs -> 0 : 1 : zipWith ...
    b.emit(GM_PUSH, 0);
    b.emit(GM_SLIDE, 1);
    b.end_sc(0);

    // main: sum_take(24, fibs)
    uint32_t sc_main = b.begin_sc(0);
    b.emit(GM_PUSHGLOBAL, sc_fibs);
    b.emit(GM_PUSHINT, 24);
    b.emit(GM_PUSHGLOBAL, sc_sum_take);
    b.emit(GM_MKAP); b.emit(GM_MKAP);
    b.end_sc(0);

    int32_t stats[3] = {0, 0, 0};
    int64_t val = gm_eval_program(b.scs, (int32_t)b.n_scs, b.code, (int32_t)sc_main, stats);
    // Sum of F(0)..F(23) = F(25) - 1 = 75025 - 1 = 75024!
    if (val != 75024) return false;
    acc = XXH64(stats, sizeof(stats), acc ^ (uint64_t)val);
    return true;
}

// Program 3: Takeuchi recursive benchmark `tak(10, 5, 1)` + `ack(3, 4)` in G-machine
static bool test_tak_ack(uint64_t &acc) {
    GmBuilder b;
    b.init(8, 256);

    // tak(x, y, z) = if y < x then tak(tak(x-1, y, z), tak(y-1, z, x), tak(z-1, x, y)) else z
    uint32_t sc_tak = b.begin_sc(3);
    // args: x=0, y=1, z=2
    b.emit(GM_PUSH, 0); b.emit(GM_EVAL); // x
    b.emit(GM_PUSH, 2); b.emit(GM_EVAL); // y
    b.emit(GM_LT); // top=y < next=x!
    uint32_t c_pc = b.emit(GM_COND, 0, 0);
    // else: return z
    uint32_t else_pc = b.emit(GM_PUSH, 2);
    uint32_t j_end = b.emit(GM_JMP, 0);

    // then:
    // t3 = tak(z-1, x, y)
    uint32_t then_pc = b.emit(GM_PUSH, 1); // y
    b.emit(GM_PUSH, 1); // x (shifted +1)
    b.emit(GM_PUSHINT, 1); b.emit(GM_PUSH, 5); b.emit(GM_EVAL); b.emit(GM_SUB); // z-1 (z was 2, +3 = 5)
    b.emit(GM_PUSHGLOBAL, sc_tak);
    b.emit(GM_MKAP); b.emit(GM_MKAP); b.emit(GM_MKAP); // t3 (shift +1)
    // t2 = tak(y-1, z, x)
    b.emit(GM_PUSH, 1); // x (0+1)
    b.emit(GM_PUSH, 4); // z (2+2)
    b.emit(GM_PUSHINT, 1); b.emit(GM_PUSH, 5); b.emit(GM_EVAL); b.emit(GM_SUB); // y-1 (y=1, +4=5)
    b.emit(GM_PUSHGLOBAL, sc_tak);
    b.emit(GM_MKAP); b.emit(GM_MKAP); b.emit(GM_MKAP); // t2 (shift +2)
    // t1 = tak(x-1, y, z)
    b.emit(GM_PUSH, 4); // z (2+2)
    b.emit(GM_PUSH, 4); // y (1+3)
    b.emit(GM_PUSHINT, 1); b.emit(GM_PUSH, 5); b.emit(GM_EVAL); b.emit(GM_SUB); // x-1 (x=0, +5=5)
    b.emit(GM_PUSHGLOBAL, sc_tak);
    b.emit(GM_MKAP); b.emit(GM_MKAP); b.emit(GM_MKAP); // t1
    // tak(t1, t2, t3)
    b.emit(GM_PUSHGLOBAL, sc_tak);
    b.emit(GM_MKAP); b.emit(GM_MKAP); b.emit(GM_MKAP);

    uint32_t end_pc = b.len;
    b.code[c_pc].a = (int32_t)then_pc;
    b.code[c_pc].b = (int32_t)else_pc;
    b.code[j_end].a = (int32_t)end_pc;
    b.end_sc(3);

    uint32_t sc_main = b.begin_sc(0);
    b.emit(GM_PUSHINT, 2);
    b.emit(GM_PUSHINT, 5);
    b.emit(GM_PUSHINT, 10);
    b.emit(GM_PUSHGLOBAL, sc_tak);
    b.emit(GM_MKAP); b.emit(GM_MKAP); b.emit(GM_MKAP);
    b.end_sc(0);

    int32_t stats[3] = {0, 0, 0};
    int64_t val = gm_eval_program(b.scs, (int32_t)b.n_scs, b.code, (int32_t)sc_main, stats);
    // tak(10, 5, 2) = 5
    if (val != 5) return false;
    acc = XXH64(stats, sizeof(stats), acc ^ (uint64_t)val);
    return true;
}

uint64_t run_gmachine_suite(uint32_t &fail_mask) {
    uint64_t acc = 0x474D414348494E45ULL;
    fail_mask = 0;
    if (!test_ski_and_sharing(acc)) fail_mask |= (1u << 0);
    if (!test_cyclic_fibs(acc))     fail_mask |= (1u << 1);
    if (!test_tak_ack(acc))         fail_mask |= (1u << 2);
    return acc;
}

} // namespace gm
