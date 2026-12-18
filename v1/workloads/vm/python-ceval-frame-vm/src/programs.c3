module programs;
import mem;
import object;
import collections;
import frame;
import ceval;

// Bytecode assembler helper for constructing PyCode objects cleanly.
struct CodeAsm {
    ushort[256] code;
    usz code_len;
    PyObj*[48] consts;
    usz consts_len;
    PyObj*[16] names;
    usz names_len;
}

fn void asm_init(CodeAsm* a) {
    a.code_len = 0;
    a.consts_len = 0;
    a.names_len = 0;
}

fn void asm_free_refs(CodeAsm* a) {
    for (usz i = 0; i < a.consts_len; i++) {
        object::py_decref(a.consts[i]);
        a.consts[i] = null;
    }
    for (usz i = 0; i < a.names_len; i++) {
        object::py_decref(a.names[i]);
        a.names[i] = null;
    }
}

fn uint asm_emit(CodeAsm* a, uint op, uint arg) {
    uint pos = (uint)a.code_len;
    a.code[a.code_len++] = ceval::ins(op, arg);
    return pos;
}

fn void asm_patch_abs(CodeAsm* a, uint pos, uint target) {
    uint op = (uint)(a.code[pos] >> 8);
    a.code[pos] = ceval::ins(op, target);
}

fn void asm_patch_rel(CodeAsm* a, uint pos, uint target) {
    uint op = (uint)(a.code[pos] >> 8);
    uint delta = target - (pos + 1);
    a.code[pos] = ceval::ins(op, delta);
}

// Takes ownership of `obj` (will be decref'd by asm_free_refs after py_code_new copies & increfs it)
fn uint asm_const(CodeAsm* a, PyObj* obj) {
    uint idx = (uint)a.consts_len;
    a.consts[a.consts_len++] = obj;
    return idx;
}

fn uint asm_name(CodeAsm* a, char* s, usz len) {
    PyObj* st = object::py_str_new(s, len);
    uint idx = (uint)a.names_len;
    a.names[a.names_len++] = st;
    return idx;
}

fn PyObj* asm_finish(CodeAsm* a, uint nlocals, uint ncells, uint nfrees, uint argc, bool is_gen) {
    PyObj* co = frame::py_code_new(
        &a.code[0], a.code_len,
        &a.consts[0], a.consts_len,
        &a.names[0], a.names_len,
        nlocals, ncells, nfrees, argc, is_gen
    );
    asm_free_refs(a);
    return co;
}

// 1a. Generator: def gen_stream(seed, count):
//       x = seed
//       for i in range(count):
//         x = ((x * 1103515245 + 12345) >> 5) & 0x7ffff
//         yield x
fn PyObj* build_gen_stream() {
    CodeAsm a;
    asm_init(&a);
    uint k_mul  = asm_const(&a, object::py_int_new(1103515245));
    uint k_add  = asm_const(&a, object::py_int_new(12345));
    uint k_sh   = asm_const(&a, object::py_int_new(5));
    uint k_mask = asm_const(&a, object::py_int_new(0x7ffff));
    uint k_none = asm_const(&a, object::py_none());

    // locals: 0=seed, 1=count, 2=x, 3=i
    asm_emit(&a, ceval::OP_LOAD_FAST, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 2);
    asm_emit(&a, ceval::OP_LOAD_FAST, 1);
    asm_emit(&a, ceval::OP_CALL_BUILTIN, (ceval::BI_RANGE << 4) | 1);
    asm_emit(&a, ceval::OP_GET_ITER, 0);

    uint l_loop = (uint)a.code_len;
    uint j_end = asm_emit(&a, ceval::OP_FOR_ITER, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 3);

    asm_emit(&a, ceval::OP_LOAD_FAST, 2);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_mul);
    asm_emit(&a, ceval::OP_BINARY_MULTIPLY, 0);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_add);
    asm_emit(&a, ceval::OP_BINARY_ADD, 0);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_sh);
    asm_emit(&a, ceval::OP_BINARY_RSHIFT, 0);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_mask);
    asm_emit(&a, ceval::OP_BINARY_AND, 0);
    asm_emit(&a, ceval::OP_DUP_TOP, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 2);
    asm_emit(&a, ceval::OP_YIELD_VALUE, 0);
    asm_emit(&a, ceval::OP_POP_TOP, 0);
    asm_emit(&a, ceval::OP_JUMP_ABSOLUTE, l_loop);

    uint l_done = (uint)a.code_len;
    asm_patch_rel(&a, j_end, l_done);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_none);
    asm_emit(&a, ceval::OP_RETURN_VALUE, 0);
    return asm_finish(&a, 4, 0, 0, 2, true);
}

// 1b. Generator: def gen_filter(src, k):
//       for v in src:
//         if (v % k) != 0: yield v
fn PyObj* build_gen_filter() {
    CodeAsm a;
    asm_init(&a);
    uint k_zero = asm_const(&a, object::py_int_new(0));
    uint k_none = asm_const(&a, object::py_none());

    // locals: 0=src, 1=k, 2=v
    asm_emit(&a, ceval::OP_LOAD_FAST, 0);
    asm_emit(&a, ceval::OP_GET_ITER, 0);

    uint l_loop = (uint)a.code_len;
    uint j_end = asm_emit(&a, ceval::OP_FOR_ITER, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 2);

    asm_emit(&a, ceval::OP_LOAD_FAST, 2);
    asm_emit(&a, ceval::OP_LOAD_FAST, 1);
    asm_emit(&a, ceval::OP_BINARY_MODULO, 0);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_zero);
    asm_emit(&a, ceval::OP_COMPARE_OP, ceval::CMP_NE);
    uint j_skip = asm_emit(&a, ceval::OP_POP_JUMP_IF_FALSE, 0);

    asm_emit(&a, ceval::OP_LOAD_FAST, 2);
    asm_emit(&a, ceval::OP_YIELD_VALUE, 0);
    asm_emit(&a, ceval::OP_POP_TOP, 0);

    asm_patch_abs(&a, j_skip, l_loop);
    asm_emit(&a, ceval::OP_JUMP_ABSOLUTE, l_loop);

    uint l_done = (uint)a.code_len;
    asm_patch_rel(&a, j_end, l_done);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_none);
    asm_emit(&a, ceval::OP_RETURN_VALUE, 0);
    return asm_finish(&a, 3, 0, 0, 2, true);
}

// 1c. Generator: def gen_map(src, fn):
//       for v in src: yield fn(v)
fn PyObj* build_gen_map() {
    CodeAsm a;
    asm_init(&a);
    uint k_none = asm_const(&a, object::py_none());

    // locals: 0=src, 1=fn, 2=v
    asm_emit(&a, ceval::OP_LOAD_FAST, 0);
    asm_emit(&a, ceval::OP_GET_ITER, 0);

    uint l_loop = (uint)a.code_len;
    uint j_end = asm_emit(&a, ceval::OP_FOR_ITER, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 2);

    asm_emit(&a, ceval::OP_LOAD_FAST, 1);
    asm_emit(&a, ceval::OP_LOAD_FAST, 2);
    asm_emit(&a, ceval::OP_CALL_FUNCTION, 1);
    asm_emit(&a, ceval::OP_YIELD_VALUE, 0);
    asm_emit(&a, ceval::OP_POP_TOP, 0);
    asm_emit(&a, ceval::OP_JUMP_ABSOLUTE, l_loop);

    uint l_done = (uint)a.code_len;
    asm_patch_rel(&a, j_end, l_done);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_none);
    asm_emit(&a, ceval::OP_RETURN_VALUE, 0);
    return asm_finish(&a, 3, 0, 0, 2, true);
}

// 1d. Closure factory: def make_affine(a, b):
//       def f(x): return ((x * a + b) ^ (x >> 2)) & 0xffffff
//       return f
fn PyObj* build_make_affine() {
    // Inner closure: locals=1(x), ncells=0, nfrees=2(a, b)
    CodeAsm inner;
    asm_init(&inner);
    uint k_two  = asm_const(&inner, object::py_int_new(2));
    uint k_mask = asm_const(&inner, object::py_int_new(0xffffff));

    asm_emit(&inner, ceval::OP_LOAD_FAST, 0);
    asm_emit(&inner, ceval::OP_LOAD_DEREF, 0); // a
    asm_emit(&inner, ceval::OP_BINARY_MULTIPLY, 0);
    asm_emit(&inner, ceval::OP_LOAD_DEREF, 1); // b
    asm_emit(&inner, ceval::OP_BINARY_ADD, 0);
    asm_emit(&inner, ceval::OP_LOAD_FAST, 0);
    asm_emit(&inner, ceval::OP_LOAD_CONST, k_two);
    asm_emit(&inner, ceval::OP_BINARY_RSHIFT, 0);
    asm_emit(&inner, ceval::OP_BINARY_XOR, 0);
    asm_emit(&inner, ceval::OP_LOAD_CONST, k_mask);
    asm_emit(&inner, ceval::OP_BINARY_AND, 0);
    asm_emit(&inner, ceval::OP_RETURN_VALUE, 0);
    PyObj* co_inner = asm_finish(&inner, 1, 0, 2, 1, false);

    // Outer factory: locals=2(a, b), ncells=2(cell_a, cell_b), nfrees=0
    CodeAsm outer;
    asm_init(&outer);
    uint k_inner = asm_const(&outer, co_inner);
    // Copy args into cellvars 0 and 1
    asm_emit(&outer, ceval::OP_LOAD_FAST, 0);
    asm_emit(&outer, ceval::OP_STORE_DEREF, 0);
    asm_emit(&outer, ceval::OP_LOAD_FAST, 1);
    asm_emit(&outer, ceval::OP_STORE_DEREF, 1);
    // Build closure tuple (cell_a, cell_b) and MAKE_FUNCTION 1
    asm_emit(&outer, ceval::OP_LOAD_CLOSURE, 0);
    asm_emit(&outer, ceval::OP_LOAD_CLOSURE, 1);
    asm_emit(&outer, ceval::OP_BUILD_TUPLE, 2);
    asm_emit(&outer, ceval::OP_LOAD_CONST, k_inner);
    asm_emit(&outer, ceval::OP_MAKE_FUNCTION, 1);
    asm_emit(&outer, ceval::OP_RETURN_VALUE, 0);
    return asm_finish(&outer, 2, 2, 0, 2, false);
}

// 2. Coroutine with bidirectional YIELD_VALUE + send():
//    def coro_accum(init):
//      acc = init
//      while True:
//        x = yield acc
//        if x is None: break
//        acc = ((acc ^ x) * 2654435761 + x) & 0xffffffff
//      return acc
fn PyObj* build_coro_accum() {
    CodeAsm a;
    asm_init(&a);
    uint k_none = asm_const(&a, object::py_none());
    uint k_mul  = asm_const(&a, object::py_int_new(2654435761));
    uint k_mask = asm_const(&a, object::py_int_new(0xffffffff));

    // locals: 0=init, 1=acc, 2=x
    asm_emit(&a, ceval::OP_LOAD_FAST, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 1);

    uint l_loop = (uint)a.code_len;
    asm_emit(&a, ceval::OP_LOAD_FAST, 1);
    asm_emit(&a, ceval::OP_YIELD_VALUE, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 2);

    asm_emit(&a, ceval::OP_LOAD_FAST, 2);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_none);
    asm_emit(&a, ceval::OP_COMPARE_OP, ceval::CMP_IS);
    uint j_done = asm_emit(&a, ceval::OP_POP_JUMP_IF_TRUE, 0);

    asm_emit(&a, ceval::OP_LOAD_FAST, 1);
    asm_emit(&a, ceval::OP_LOAD_FAST, 2);
    asm_emit(&a, ceval::OP_BINARY_XOR, 0);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_mul);
    asm_emit(&a, ceval::OP_BINARY_MULTIPLY, 0);
    asm_emit(&a, ceval::OP_LOAD_FAST, 2);
    asm_emit(&a, ceval::OP_BINARY_ADD, 0);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_mask);
    asm_emit(&a, ceval::OP_BINARY_AND, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 1);
    asm_emit(&a, ceval::OP_JUMP_ABSOLUTE, l_loop);

    uint l_end = (uint)a.code_len;
    asm_patch_abs(&a, j_done, l_end);
    asm_emit(&a, ceval::OP_LOAD_FAST, 1);
    asm_emit(&a, ceval::OP_RETURN_VALUE, 0);
    return asm_finish(&a, 3, 0, 0, 1, true);
}

// 3. Closure-Memoized Recursive Fibonacci using PyDict + SETUP_EXCEPT (KeyError)
//    def fib(n):  (freevar 0 = cache dict, global "fib" for recursion)
//      try: return cache[n]
//      except KeyError:
//        if n <= 1: res = n
//        else: res = (fib(n-1) + fib(n-2)) % 1000000007
//        cache[n] = res
//        return res
fn PyObj* build_make_memo_fib() {
    CodeAsm inner;
    asm_init(&inner);
    uint k_one = asm_const(&inner, object::py_int_new(1));
    uint k_two = asm_const(&inner, object::py_int_new(2));
    uint k_mod = asm_const(&inner, object::py_int_new(1000000007));
    char[3] g_fib = { 'f', 'i', 'b' };
    uint n_fib = asm_name(&inner, &g_fib[0], 3);

    // locals: 0=n, 1=res; freevar 0=cache
    uint j_exc = asm_emit(&inner, ceval::OP_SETUP_EXCEPT, 0);
    asm_emit(&inner, ceval::OP_LOAD_DEREF, 0);
    asm_emit(&inner, ceval::OP_LOAD_FAST, 0);
    asm_emit(&inner, ceval::OP_BINARY_SUBSCR, 0);
    asm_emit(&inner, ceval::OP_POP_BLOCK, 0);
    asm_emit(&inner, ceval::OP_RETURN_VALUE, 0);

    // except KeyError handler: pop exc code
    uint l_handler = (uint)inner.code_len;
    asm_patch_rel(&inner, j_exc, l_handler);
    asm_emit(&inner, ceval::OP_POP_TOP, 0);

    asm_emit(&inner, ceval::OP_LOAD_FAST, 0);
    asm_emit(&inner, ceval::OP_LOAD_CONST, k_one);
    asm_emit(&inner, ceval::OP_COMPARE_OP, ceval::CMP_LE);
    uint j_rec = asm_emit(&inner, ceval::OP_POP_JUMP_IF_FALSE, 0);

    // res = n
    asm_emit(&inner, ceval::OP_LOAD_FAST, 0);
    asm_emit(&inner, ceval::OP_STORE_FAST, 1);
    uint j_store = asm_emit(&inner, ceval::OP_JUMP_FORWARD, 0);

    // res = (fib(n - 1) + fib(n - 2)) % 1000000007
    uint l_rec = (uint)inner.code_len;
    asm_patch_abs(&inner, j_rec, l_rec);
    asm_emit(&inner, ceval::OP_LOAD_GLOBAL, n_fib);
    asm_emit(&inner, ceval::OP_LOAD_FAST, 0);
    asm_emit(&inner, ceval::OP_LOAD_CONST, k_one);
    asm_emit(&inner, ceval::OP_BINARY_SUBTRACT, 0);
    asm_emit(&inner, ceval::OP_CALL_FUNCTION, 1);

    asm_emit(&inner, ceval::OP_LOAD_GLOBAL, n_fib);
    asm_emit(&inner, ceval::OP_LOAD_FAST, 0);
    asm_emit(&inner, ceval::OP_LOAD_CONST, k_two);
    asm_emit(&inner, ceval::OP_BINARY_SUBTRACT, 0);
    asm_emit(&inner, ceval::OP_CALL_FUNCTION, 1);

    asm_emit(&inner, ceval::OP_BINARY_ADD, 0);
    asm_emit(&inner, ceval::OP_LOAD_CONST, k_mod);
    asm_emit(&inner, ceval::OP_BINARY_MODULO, 0);
    asm_emit(&inner, ceval::OP_STORE_FAST, 1);

    // cache[n] = res; return res
    uint l_store = (uint)inner.code_len;
    asm_patch_rel(&inner, j_store, l_store);
    asm_emit(&inner, ceval::OP_LOAD_FAST, 1);
    asm_emit(&inner, ceval::OP_LOAD_DEREF, 0);
    asm_emit(&inner, ceval::OP_LOAD_FAST, 0);
    asm_emit(&inner, ceval::OP_STORE_SUBSCR, 0);
    asm_emit(&inner, ceval::OP_LOAD_FAST, 1);
    asm_emit(&inner, ceval::OP_RETURN_VALUE, 0);
    PyObj* co_inner = asm_finish(&inner, 2, 0, 1, 1, false);

    // Factory: cache = {}; return fib_closure
    CodeAsm outer;
    asm_init(&outer);
    uint k_inner = asm_const(&outer, co_inner);
    asm_emit(&outer, ceval::OP_BUILD_MAP, 0);
    asm_emit(&outer, ceval::OP_STORE_DEREF, 0);
    asm_emit(&outer, ceval::OP_LOAD_CLOSURE, 0);
    asm_emit(&outer, ceval::OP_BUILD_TUPLE, 1);
    asm_emit(&outer, ceval::OP_LOAD_CONST, k_inner);
    asm_emit(&outer, ceval::OP_MAKE_FUNCTION, 1);
    asm_emit(&outer, ceval::OP_RETURN_VALUE, 0);
    return asm_finish(&outer, 0, 1, 0, 0, false);
}

// 4. Recursive Quicksort over PyList in CPython bytecode:
//    def qsort(arr, lo, hi):
//      if lo >= hi: return None
//      pivot = arr[hi]; i = lo - 1
//      for j in range(lo, hi):
//        if arr[j] <= pivot:
//          i += 1
//          t = arr[i]; arr[i] = arr[j]; arr[j] = t
//      i += 1
//      t = arr[i]; arr[i] = arr[hi]; arr[hi] = t
//      qsort(arr, lo, i - 1); qsort(arr, i + 1, hi)
fn PyObj* build_qsort() {
    CodeAsm a;
    asm_init(&a);
    uint k_one  = asm_const(&a, object::py_int_new(1));
    uint k_none = asm_const(&a, object::py_none());
    char[5] g_qs = { 'q', 's', 'o', 'r', 't' };
    uint n_qs = asm_name(&a, &g_qs[0], 5);

    // locals: 0=arr, 1=lo, 2=hi, 3=pivot, 4=i, 5=j, 6=tmp
    asm_emit(&a, ceval::OP_LOAD_FAST, 1);
    asm_emit(&a, ceval::OP_LOAD_FAST, 2);
    asm_emit(&a, ceval::OP_COMPARE_OP, ceval::CMP_GE);
    uint j_ret = asm_emit(&a, ceval::OP_POP_JUMP_IF_TRUE, 0);

    // pivot = arr[hi]
    asm_emit(&a, ceval::OP_LOAD_FAST, 0);
    asm_emit(&a, ceval::OP_LOAD_FAST, 2);
    asm_emit(&a, ceval::OP_BINARY_SUBSCR, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 3);

    // i = lo - 1
    asm_emit(&a, ceval::OP_LOAD_FAST, 1);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_one);
    asm_emit(&a, ceval::OP_BINARY_SUBTRACT, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 4);

    // for j in range(lo, hi):
    asm_emit(&a, ceval::OP_LOAD_FAST, 1);
    asm_emit(&a, ceval::OP_LOAD_FAST, 2);
    asm_emit(&a, ceval::OP_CALL_BUILTIN, (ceval::BI_RANGE << 4) | 2);
    asm_emit(&a, ceval::OP_GET_ITER, 0);

    uint l_loop = (uint)a.code_len;
    uint j_end = asm_emit(&a, ceval::OP_FOR_ITER, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 5);

    // if arr[j] <= pivot:
    asm_emit(&a, ceval::OP_LOAD_FAST, 0);
    asm_emit(&a, ceval::OP_LOAD_FAST, 5);
    asm_emit(&a, ceval::OP_BINARY_SUBSCR, 0);
    asm_emit(&a, ceval::OP_LOAD_FAST, 3);
    asm_emit(&a, ceval::OP_COMPARE_OP, ceval::CMP_LE);
    uint j_skip = asm_emit(&a, ceval::OP_POP_JUMP_IF_FALSE, 0);

    // i += 1
    asm_emit(&a, ceval::OP_LOAD_FAST, 4);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_one);
    asm_emit(&a, ceval::OP_BINARY_ADD, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 4);

    // tmp = arr[i]; arr[i] = arr[j]; arr[j] = tmp
    asm_emit(&a, ceval::OP_LOAD_FAST, 0);
    asm_emit(&a, ceval::OP_LOAD_FAST, 4);
    asm_emit(&a, ceval::OP_BINARY_SUBSCR, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 6);

    asm_emit(&a, ceval::OP_LOAD_FAST, 0);
    asm_emit(&a, ceval::OP_LOAD_FAST, 5);
    asm_emit(&a, ceval::OP_BINARY_SUBSCR, 0);
    asm_emit(&a, ceval::OP_LOAD_FAST, 0);
    asm_emit(&a, ceval::OP_LOAD_FAST, 4);
    asm_emit(&a, ceval::OP_STORE_SUBSCR, 0);

    asm_emit(&a, ceval::OP_LOAD_FAST, 6);
    asm_emit(&a, ceval::OP_LOAD_FAST, 0);
    asm_emit(&a, ceval::OP_LOAD_FAST, 5);
    asm_emit(&a, ceval::OP_STORE_SUBSCR, 0);

    asm_patch_abs(&a, j_skip, l_loop);
    asm_emit(&a, ceval::OP_JUMP_ABSOLUTE, l_loop);

    // After loop: i += 1; swap(arr[i], arr[hi])
    uint l_after = (uint)a.code_len;
    asm_patch_rel(&a, j_end, l_after);

    asm_emit(&a, ceval::OP_LOAD_FAST, 4);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_one);
    asm_emit(&a, ceval::OP_BINARY_ADD, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 4);

    asm_emit(&a, ceval::OP_LOAD_FAST, 0);
    asm_emit(&a, ceval::OP_LOAD_FAST, 4);
    asm_emit(&a, ceval::OP_BINARY_SUBSCR, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 6);

    asm_emit(&a, ceval::OP_LOAD_FAST, 3);
    asm_emit(&a, ceval::OP_LOAD_FAST, 0);
    asm_emit(&a, ceval::OP_LOAD_FAST, 4);
    asm_emit(&a, ceval::OP_STORE_SUBSCR, 0);

    asm_emit(&a, ceval::OP_LOAD_FAST, 6);
    asm_emit(&a, ceval::OP_LOAD_FAST, 0);
    asm_emit(&a, ceval::OP_LOAD_FAST, 2);
    asm_emit(&a, ceval::OP_STORE_SUBSCR, 0);

    // qsort(arr, lo, i - 1)
    asm_emit(&a, ceval::OP_LOAD_GLOBAL, n_qs);
    asm_emit(&a, ceval::OP_LOAD_FAST, 0);
    asm_emit(&a, ceval::OP_LOAD_FAST, 1);
    asm_emit(&a, ceval::OP_LOAD_FAST, 4);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_one);
    asm_emit(&a, ceval::OP_BINARY_SUBTRACT, 0);
    asm_emit(&a, ceval::OP_CALL_FUNCTION, 3);
    asm_emit(&a, ceval::OP_POP_TOP, 0);

    // qsort(arr, i + 1, hi)
    asm_emit(&a, ceval::OP_LOAD_GLOBAL, n_qs);
    asm_emit(&a, ceval::OP_LOAD_FAST, 0);
    asm_emit(&a, ceval::OP_LOAD_FAST, 4);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_one);
    asm_emit(&a, ceval::OP_BINARY_ADD, 0);
    asm_emit(&a, ceval::OP_LOAD_FAST, 2);
    asm_emit(&a, ceval::OP_CALL_FUNCTION, 3);
    asm_emit(&a, ceval::OP_POP_TOP, 0);

    uint l_ret = (uint)a.code_len;
    asm_patch_abs(&a, j_ret, l_ret);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_none);
    asm_emit(&a, ceval::OP_RETURN_VALUE, 0);
    return asm_finish(&a, 7, 0, 0, 3, false);
}

// 5. Division with ZeroDivisionError exception recovery in bytecode:
//    def safe_div_sum(n):
//      acc = 0
//      for i in range(n):
//        try: acc += (i * 97 + 11) // ((i % 7) - 3)
//        except ZeroDivisionError: acc ^= 0x5a5a
//      return acc
fn PyObj* build_safe_div_sum() {
    CodeAsm a;
    asm_init(&a);
    uint k_zero = asm_const(&a, object::py_int_new(0));
    uint k_97   = asm_const(&a, object::py_int_new(97));
    uint k_11   = asm_const(&a, object::py_int_new(11));
    uint k_7    = asm_const(&a, object::py_int_new(7));
    uint k_3    = asm_const(&a, object::py_int_new(3));
    uint k_xor  = asm_const(&a, object::py_int_new(0x5a5a));

    // locals: 0=n, 1=acc, 2=i
    asm_emit(&a, ceval::OP_LOAD_CONST, k_zero);
    asm_emit(&a, ceval::OP_STORE_FAST, 1);

    asm_emit(&a, ceval::OP_LOAD_FAST, 0);
    asm_emit(&a, ceval::OP_CALL_BUILTIN, (ceval::BI_RANGE << 4) | 1);
    asm_emit(&a, ceval::OP_GET_ITER, 0);

    uint l_loop = (uint)a.code_len;
    uint j_end = asm_emit(&a, ceval::OP_FOR_ITER, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 2);

    uint j_exc = asm_emit(&a, ceval::OP_SETUP_EXCEPT, 0);
    asm_emit(&a, ceval::OP_LOAD_FAST, 1);
    asm_emit(&a, ceval::OP_LOAD_FAST, 2);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_97);
    asm_emit(&a, ceval::OP_BINARY_MULTIPLY, 0);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_11);
    asm_emit(&a, ceval::OP_BINARY_ADD, 0);
    asm_emit(&a, ceval::OP_LOAD_FAST, 2);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_7);
    asm_emit(&a, ceval::OP_BINARY_MODULO, 0);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_3);
    asm_emit(&a, ceval::OP_BINARY_SUBTRACT, 0);
    asm_emit(&a, ceval::OP_BINARY_FLOOR_DIVIDE, 0);
    asm_emit(&a, ceval::OP_BINARY_ADD, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 1);
    asm_emit(&a, ceval::OP_POP_BLOCK, 0);
    asm_emit(&a, ceval::OP_JUMP_ABSOLUTE, l_loop);

    uint l_exc = (uint)a.code_len;
    asm_patch_rel(&a, j_exc, l_exc);
    asm_emit(&a, ceval::OP_POP_TOP, 0); // discard exc code
    asm_emit(&a, ceval::OP_LOAD_FAST, 1);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_xor);
    asm_emit(&a, ceval::OP_BINARY_XOR, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 1);
    asm_emit(&a, ceval::OP_JUMP_ABSOLUTE, l_loop);

    uint l_done = (uint)a.code_len;
    asm_patch_rel(&a, j_end, l_done);
    asm_emit(&a, ceval::OP_LOAD_FAST, 1);
    asm_emit(&a, ceval::OP_RETURN_VALUE, 0);
    return asm_finish(&a, 3, 0, 0, 1, false);
}

// Top-level driver script compiled to CPython bytecode:
// Exercises all 5 engines (3-stage generator pipeline + closures, send() coroutine,
// closure-memoized fib with KeyError catch, PyDict resize + PyList qsort, ZeroDivisionError catch).
fn PyObj* build_driver_module() {
    CodeAsm a;
    asm_init(&a);

    uint k_gen_stream  = asm_const(&a, build_gen_stream());
    uint k_gen_filter  = asm_const(&a, build_gen_filter());
    uint k_gen_map     = asm_const(&a, build_gen_map());
    uint k_make_affine = asm_const(&a, build_make_affine());
    uint k_coro_accum  = asm_const(&a, build_coro_accum());
    uint k_make_fib    = asm_const(&a, build_make_memo_fib());
    uint k_qsort       = asm_const(&a, build_qsort());
    uint k_safe_div    = asm_const(&a, build_safe_div_sum());

    uint k_zero   = asm_const(&a, object::py_int_new(0));
    uint k_one    = asm_const(&a, object::py_int_new(1));
    uint k_three  = asm_const(&a, object::py_int_new(3));
    uint k_seven  = asm_const(&a, object::py_int_new(7));
    uint k_12     = asm_const(&a, object::py_int_new(12));
    uint k_13     = asm_const(&a, object::py_int_new(13));
    uint k_55     = asm_const(&a, object::py_int_new(55));
    uint k_80     = asm_const(&a, object::py_int_new(80));
    uint k_120    = asm_const(&a, object::py_int_new(120));
    uint k_140    = asm_const(&a, object::py_int_new(140));
    uint k_prime  = asm_const(&a, object::py_int_new(0x100000001b3));
    uint k_none   = asm_const(&a, object::py_none());

    char[3] s_fib = { 'f', 'i', 'b' };
    char[5] s_qs  = { 'q', 's', 'o', 'r', 't' };
    uint n_fib = asm_name(&a, &s_fib[0], 3);
    uint n_qs  = asm_name(&a, &s_qs[0], 5);

    // locals:
    //  0=gen_stream, 1=gen_filter, 2=gen_map, 3=make_affine,
    //  4=coro_accum, 5=acc, 6=r, 7=pipe, 8=v, 9=coro, 10=dict, 11=list
    asm_emit(&a, ceval::OP_LOAD_CONST, k_gen_stream);  asm_emit(&a, ceval::OP_MAKE_FUNCTION, 0); asm_emit(&a, ceval::OP_STORE_FAST, 0);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_gen_filter);  asm_emit(&a, ceval::OP_MAKE_FUNCTION, 0); asm_emit(&a, ceval::OP_STORE_FAST, 1);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_gen_map);     asm_emit(&a, ceval::OP_MAKE_FUNCTION, 0); asm_emit(&a, ceval::OP_STORE_FAST, 2);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_make_affine); asm_emit(&a, ceval::OP_MAKE_FUNCTION, 0); asm_emit(&a, ceval::OP_STORE_FAST, 3);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_coro_accum);  asm_emit(&a, ceval::OP_MAKE_FUNCTION, 0); asm_emit(&a, ceval::OP_STORE_FAST, 4);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_qsort);       asm_emit(&a, ceval::OP_MAKE_FUNCTION, 0); asm_emit(&a, ceval::OP_STORE_GLOBAL, n_qs);

    // acc = 0
    asm_emit(&a, ceval::OP_LOAD_CONST, k_zero);
    asm_emit(&a, ceval::OP_STORE_FAST, 5);

    // Phase A: 12 rounds of 3-stage lazy generator pipeline + coroutine send()!
    // coro = coro_accum(13); next(coro) (prime coroutine to first yield)
    asm_emit(&a, ceval::OP_LOAD_FAST, 4);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_13);
    asm_emit(&a, ceval::OP_CALL_FUNCTION, 1);
    asm_emit(&a, ceval::OP_DUP_TOP, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 9);
    asm_emit(&a, ceval::OP_CALL_BUILTIN, (ceval::BI_NEXT << 4) | 1);
    asm_emit(&a, ceval::OP_POP_TOP, 0);

    // for r in range(12):
    asm_emit(&a, ceval::OP_LOAD_CONST, k_12);
    asm_emit(&a, ceval::OP_CALL_BUILTIN, (ceval::BI_RANGE << 4) | 1);
    asm_emit(&a, ceval::OP_GET_ITER, 0);

    uint l_rloop = (uint)a.code_len;
    uint j_rend = asm_emit(&a, ceval::OP_FOR_ITER, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 6);

    // pipe = gen_map(gen_filter(gen_stream(r * 7 + 13, 120), 3), make_affine(r + 3, 13))
    asm_emit(&a, ceval::OP_LOAD_FAST, 2); // gen_map
    asm_emit(&a, ceval::OP_LOAD_FAST, 1); // gen_filter
    asm_emit(&a, ceval::OP_LOAD_FAST, 0); // gen_stream
    asm_emit(&a, ceval::OP_LOAD_FAST, 6);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_seven);
    asm_emit(&a, ceval::OP_BINARY_MULTIPLY, 0);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_13);
    asm_emit(&a, ceval::OP_BINARY_ADD, 0);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_120);
    asm_emit(&a, ceval::OP_CALL_FUNCTION, 2); // gen_stream(...)
    asm_emit(&a, ceval::OP_LOAD_CONST, k_three);
    asm_emit(&a, ceval::OP_CALL_FUNCTION, 2); // gen_filter(...)
    asm_emit(&a, ceval::OP_LOAD_FAST, 3); // make_affine
    asm_emit(&a, ceval::OP_LOAD_FAST, 6);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_three);
    asm_emit(&a, ceval::OP_BINARY_ADD, 0);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_13);
    asm_emit(&a, ceval::OP_CALL_FUNCTION, 2); // affine closure
    asm_emit(&a, ceval::OP_CALL_FUNCTION, 2); // gen_map(...)
    asm_emit(&a, ceval::OP_GET_ITER, 0);

    uint l_ploop = (uint)a.code_len;
    uint j_pend = asm_emit(&a, ceval::OP_FOR_ITER, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 8);
    // acc = coro.send(v)
    asm_emit(&a, ceval::OP_LOAD_FAST, 9);
    asm_emit(&a, ceval::OP_LOAD_FAST, 8);
    asm_emit(&a, ceval::OP_CALL_BUILTIN, (ceval::BI_SEND << 4) | 2);
    asm_emit(&a, ceval::OP_STORE_FAST, 5);
    asm_emit(&a, ceval::OP_JUMP_ABSOLUTE, l_ploop);

    uint l_pafter = (uint)a.code_len;
    asm_patch_rel(&a, j_pend, l_pafter);
    asm_emit(&a, ceval::OP_JUMP_ABSOLUTE, l_rloop);

    uint l_rafter = (uint)a.code_len;
    asm_patch_rel(&a, j_rend, l_rafter);

    // Close coroutine gracefully by sending None (catches StopIteration)
    uint j_cstop = asm_emit(&a, ceval::OP_SETUP_EXCEPT, 0);
    asm_emit(&a, ceval::OP_LOAD_FAST, 9);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_none);
    asm_emit(&a, ceval::OP_CALL_BUILTIN, (ceval::BI_SEND << 4) | 2);
    asm_emit(&a, ceval::OP_POP_TOP, 0);
    asm_emit(&a, ceval::OP_POP_BLOCK, 0);
    uint j_cafter = asm_emit(&a, ceval::OP_JUMP_FORWARD, 0);
    uint l_cexc = (uint)a.code_len;
    asm_patch_rel(&a, j_cstop, l_cexc);
    asm_emit(&a, ceval::OP_POP_TOP, 0);
    uint l_cdone = (uint)a.code_len;
    asm_patch_rel(&a, j_cafter, l_cdone);

    // Phase B: Closure-memoized Fibonacci(55) with PyDict KeyError exception catch!
    asm_emit(&a, ceval::OP_LOAD_CONST, k_make_fib);
    asm_emit(&a, ceval::OP_MAKE_FUNCTION, 0);
    asm_emit(&a, ceval::OP_CALL_FUNCTION, 0);
    asm_emit(&a, ceval::OP_STORE_GLOBAL, n_fib);

    asm_emit(&a, ceval::OP_LOAD_FAST, 5);
    asm_emit(&a, ceval::OP_LOAD_GLOBAL, n_fib);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_55);
    asm_emit(&a, ceval::OP_CALL_FUNCTION, 1);
    asm_emit(&a, ceval::OP_BINARY_XOR, 0);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_prime);
    asm_emit(&a, ceval::OP_BINARY_MULTIPLY, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 5);

    // Phase C: PyDict perturbation-probing resize (80 entries) + PyList recursive Quicksort!
    asm_emit(&a, ceval::OP_BUILD_MAP, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 10); // dict
    asm_emit(&a, ceval::OP_BUILD_LIST, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 11); // list

    // Fill dict[k] = val for i in range(80) using gen_stream(77, 80)
    asm_emit(&a, ceval::OP_LOAD_FAST, 0);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_55);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_80);
    asm_emit(&a, ceval::OP_CALL_FUNCTION, 2);
    asm_emit(&a, ceval::OP_GET_ITER, 0);

    uint l_dloop = (uint)a.code_len;
    uint j_dend = asm_emit(&a, ceval::OP_FOR_ITER, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 8);
    // dict[v] = (v ^ 0x555)
    asm_emit(&a, ceval::OP_LOAD_FAST, 8);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_13);
    asm_emit(&a, ceval::OP_BINARY_XOR, 0);
    asm_emit(&a, ceval::OP_LOAD_FAST, 10);
    asm_emit(&a, ceval::OP_LOAD_FAST, 8);
    asm_emit(&a, ceval::OP_STORE_SUBSCR, 0);
    asm_emit(&a, ceval::OP_JUMP_ABSOLUTE, l_dloop);

    uint l_dafter = (uint)a.code_len;
    asm_patch_rel(&a, j_dend, l_dafter);

    // Iterate dict keys into list via FOR_ITER + BI_APPEND
    asm_emit(&a, ceval::OP_LOAD_FAST, 10);
    asm_emit(&a, ceval::OP_GET_ITER, 0);
    uint l_kloop = (uint)a.code_len;
    uint j_kend = asm_emit(&a, ceval::OP_FOR_ITER, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 8);
    asm_emit(&a, ceval::OP_LOAD_FAST, 11);
    asm_emit(&a, ceval::OP_LOAD_FAST, 8);
    asm_emit(&a, ceval::OP_CALL_BUILTIN, (ceval::BI_APPEND << 4) | 2);
    asm_emit(&a, ceval::OP_POP_TOP, 0);
    asm_emit(&a, ceval::OP_JUMP_ABSOLUTE, l_kloop);

    uint l_kafter = (uint)a.code_len;
    asm_patch_rel(&a, j_kend, l_kafter);

    // qsort(list, 0, len(list) - 1)
    asm_emit(&a, ceval::OP_LOAD_GLOBAL, n_qs);
    asm_emit(&a, ceval::OP_LOAD_FAST, 11);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_zero);
    asm_emit(&a, ceval::OP_LOAD_FAST, 11);
    asm_emit(&a, ceval::OP_CALL_BUILTIN, (ceval::BI_LEN << 4) | 1);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_one);
    asm_emit(&a, ceval::OP_BINARY_SUBTRACT, 0);
    asm_emit(&a, ceval::OP_CALL_FUNCTION, 3);
    asm_emit(&a, ceval::OP_POP_TOP, 0);

    // Fold sorted list items into acc
    asm_emit(&a, ceval::OP_LOAD_FAST, 11);
    asm_emit(&a, ceval::OP_GET_ITER, 0);
    uint l_sloop = (uint)a.code_len;
    uint j_send = asm_emit(&a, ceval::OP_FOR_ITER, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 8);
    asm_emit(&a, ceval::OP_LOAD_FAST, 5);
    asm_emit(&a, ceval::OP_LOAD_FAST, 8);
    asm_emit(&a, ceval::OP_BINARY_XOR, 0);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_prime);
    asm_emit(&a, ceval::OP_BINARY_MULTIPLY, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 5);
    asm_emit(&a, ceval::OP_JUMP_ABSOLUTE, l_sloop);

    uint l_safter = (uint)a.code_len;
    asm_patch_rel(&a, j_send, l_safter);

    // Phase D: safe_div_sum(140) exercising ZeroDivisionError recovery
    asm_emit(&a, ceval::OP_LOAD_FAST, 5);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_safe_div);
    asm_emit(&a, ceval::OP_MAKE_FUNCTION, 0);
    asm_emit(&a, ceval::OP_LOAD_CONST, k_140);
    asm_emit(&a, ceval::OP_CALL_FUNCTION, 1);
    asm_emit(&a, ceval::OP_BINARY_XOR, 0);
    asm_emit(&a, ceval::OP_STORE_FAST, 5);

    asm_emit(&a, ceval::OP_LOAD_FAST, 5);
    asm_emit(&a, ceval::OP_RETURN_VALUE, 0);
    return asm_finish(&a, 12, 0, 0, 0, false);
}
