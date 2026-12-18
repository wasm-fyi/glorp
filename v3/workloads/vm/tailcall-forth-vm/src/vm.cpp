#include "vm.hpp"

namespace forth {

void ForthVM::reset() {
    code_len = 0;
    dict_count = 0;
    dict_head = -1;
    steps = 0;
    branches = 0;
    result = 0;
    for (size_t i = 0; i < MEM_CAP; i++) mem[i] = 0;
    for (size_t i = 0; i < STACK_CAP; i++) {
        dstack[i] = 0;
        rstack[i] = 0;
    }
}

int32_t ForthVM::add_word(const char* name, int32_t xt) {
    uint32_t len = 0;
    const char* p = name;
    while (*p++) len++;
    int32_t idx = dict_count++;
    dict[idx] = DictEntry{fnv1a_cstr(name), xt, dict_head, len};
    dict_head = idx;
    return idx;
}

int32_t ForthVM::find_word_by_hash(uint32_t h) const {
    int32_t cur = dict_head;
    while (cur >= 0) {
        if (dict[cur].name_hash == h) {
            return dict[cur].xt;
        }
        cur = dict[cur].prev;
    }
    return -1;
}

using Handler = uint32_t (*)(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp);

extern const Handler kHandlers[static_cast<size_t>(Op::COUNT)];

#define DISPATCH()                                                                 \
    do {                                                                           \
        vm->steps++;                                                               \
        const Cell next_cell = *ip++;                                              \
        [[clang::musttail]] return kHandlers[static_cast<uint8_t>(next_cell.op)](  \
            vm, ip, sp, rp);                                                       \
    } while (0)

// Direct musttail trampoline so both return_call and return_call_indirect are exercised
__attribute__((noinline))
static uint32_t dispatch_branch(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    vm->branches++;
    DISPATCH();
}

static uint32_t op_halt(ForthVM* vm, const Cell*, int32_t* sp, int32_t*) {
    uint32_t top = (sp > vm->dstack) ? static_cast<uint32_t>(sp[-1]) : 0u;
    vm->result = top ^ (vm->steps * 2654435761u) ^ (vm->branches * 2246822519u);
    return vm->result;
}

static uint32_t op_lit(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    *sp++ = ip[-1].imm;
    DISPATCH();
}

static uint32_t op_dup(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t a = sp[-1];
    *sp++ = a;
    DISPATCH();
}

static uint32_t op_drop(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    sp--;
    DISPATCH();
}

static uint32_t op_swap(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t a = sp[-1];
    sp[-1] = sp[-2];
    sp[-2] = a;
    DISPATCH();
}

static uint32_t op_over(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    *sp++ = sp[-2];
    DISPATCH();
}

static uint32_t op_rot(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t c = sp[-1];
    int32_t b = sp[-2];
    int32_t a = sp[-3];
    sp[-3] = b;
    sp[-2] = c;
    sp[-1] = a;
    DISPATCH();
}

static uint32_t op_nip(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    sp[-2] = sp[-1];
    sp--;
    DISPATCH();
}

static uint32_t op_tuck(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t b = sp[-1];
    int32_t a = sp[-2];
    sp[-2] = b;
    sp[-1] = a;
    *sp++ = b;
    DISPATCH();
}

static uint32_t op_dup2(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t a = sp[-2];
    int32_t b = sp[-1];
    *sp++ = a;
    *sp++ = b;
    DISPATCH();
}

static uint32_t op_tor(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    *rp++ = *--sp;
    DISPATCH();
}

static uint32_t op_fromr(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    *sp++ = *--rp;
    DISPATCH();
}

static uint32_t op_rfetch(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    *sp++ = rp[-1];
    DISPATCH();
}

static uint32_t op_add(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t b = *--sp;
    sp[-1] = static_cast<int32_t>(static_cast<uint32_t>(sp[-1]) + static_cast<uint32_t>(b));
    DISPATCH();
}

static uint32_t op_sub(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t b = *--sp;
    sp[-1] = static_cast<int32_t>(static_cast<uint32_t>(sp[-1]) - static_cast<uint32_t>(b));
    DISPATCH();
}

static uint32_t op_mul(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t b = *--sp;
    sp[-1] = static_cast<int32_t>(static_cast<uint32_t>(sp[-1]) * static_cast<uint32_t>(b));
    DISPATCH();
}

static uint32_t op_div(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t b = *--sp;
    sp[-1] = (b != 0) ? (sp[-1] / b) : 0;
    DISPATCH();
}

static uint32_t op_mod(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t b = *--sp;
    sp[-1] = (b != 0) ? (sp[-1] % b) : 0;
    DISPATCH();
}

static uint32_t op_neg(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    sp[-1] = -sp[-1];
    DISPATCH();
}

static uint32_t op_inc(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    sp[-1] += 1;
    DISPATCH();
}

static uint32_t op_dec(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    sp[-1] -= 1;
    DISPATCH();
}

static uint32_t op_shl(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    uint32_t shift = static_cast<uint32_t>(*--sp) & 31u;
    sp[-1] = static_cast<int32_t>(static_cast<uint32_t>(sp[-1]) << shift);
    DISPATCH();
}

static uint32_t op_shr(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    uint32_t shift = static_cast<uint32_t>(*--sp) & 31u;
    sp[-1] = static_cast<int32_t>(static_cast<uint32_t>(sp[-1]) >> shift);
    DISPATCH();
}

static uint32_t op_and(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t b = *--sp;
    sp[-1] &= b;
    DISPATCH();
}

static uint32_t op_or(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t b = *--sp;
    sp[-1] |= b;
    DISPATCH();
}

static uint32_t op_xor(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t b = *--sp;
    sp[-1] ^= b;
    DISPATCH();
}

static uint32_t op_eq(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t b = *--sp;
    sp[-1] = (sp[-1] == b) ? -1 : 0;
    DISPATCH();
}

static uint32_t op_ne(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t b = *--sp;
    sp[-1] = (sp[-1] != b) ? -1 : 0;
    DISPATCH();
}

static uint32_t op_lt(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t b = *--sp;
    sp[-1] = (sp[-1] < b) ? -1 : 0;
    DISPATCH();
}

static uint32_t op_gt(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t b = *--sp;
    sp[-1] = (sp[-1] > b) ? -1 : 0;
    DISPATCH();
}

static uint32_t op_le(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t b = *--sp;
    sp[-1] = (sp[-1] <= b) ? -1 : 0;
    DISPATCH();
}

static uint32_t op_ge(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t b = *--sp;
    sp[-1] = (sp[-1] >= b) ? -1 : 0;
    DISPATCH();
}

static uint32_t op_zeq(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    sp[-1] = (sp[-1] == 0) ? -1 : 0;
    DISPATCH();
}

static uint32_t op_load(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    uint32_t addr = static_cast<uint32_t>(sp[-1]) & (MEM_CAP - 1);
    sp[-1] = vm->mem[addr];
    DISPATCH();
}

static uint32_t op_store(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    uint32_t addr = static_cast<uint32_t>(*--sp) & (MEM_CAP - 1);
    int32_t val = *--sp;
    vm->mem[addr] = val;
    DISPATCH();
}

static uint32_t op_addstore(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    uint32_t addr = static_cast<uint32_t>(*--sp) & (MEM_CAP - 1);
    int32_t delta = *--sp;
    vm->mem[addr] = static_cast<int32_t>(
        static_cast<uint32_t>(vm->mem[addr]) + static_cast<uint32_t>(delta));
    DISPATCH();
}

static uint32_t op_jmp(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    const Cell* target = &vm->code[ip[-1].imm];
    [[clang::musttail]] return dispatch_branch(vm, target, sp, rp);
}

static uint32_t op_jz(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t cond = *--sp;
    const Cell* target = (cond == 0) ? &vm->code[ip[-1].imm] : ip;
    [[clang::musttail]] return dispatch_branch(vm, target, sp, rp);
}

static uint32_t op_call(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    *rp++ = static_cast<int32_t>(ip - vm->code);
    const Cell* target = &vm->code[ip[-1].imm];
    [[clang::musttail]] return dispatch_branch(vm, target, sp, rp);
}

static uint32_t op_ret(ForthVM* vm, const Cell*, int32_t* sp, int32_t* rp) {
    int32_t ret_pc = *--rp;
    [[clang::musttail]] return dispatch_branch(vm, &vm->code[ret_pc], sp, rp);
}

static uint32_t op_find(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    uint32_t h = static_cast<uint32_t>(ip[-1].imm);
    *sp++ = vm->find_word_by_hash(h);
    DISPATCH();
}

static uint32_t op_execute(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    int32_t xt = *--sp;
    *rp++ = static_cast<int32_t>(ip - vm->code);
    [[clang::musttail]] return dispatch_branch(vm, &vm->code[xt], sp, rp);
}

static uint32_t op_hashmix(ForthVM* vm, const Cell* ip, int32_t* sp, int32_t* rp) {
    uint32_t v = static_cast<uint32_t>(*--sp);
    uint32_t h = static_cast<uint32_t>(sp[-1]);
    h = (h ^ v) * 16777619u;
    sp[-1] = static_cast<int32_t>(h);
    DISPATCH();
}

const Handler kHandlers[static_cast<size_t>(Op::COUNT)] = {
    op_halt,
    op_lit,
    op_dup,
    op_drop,
    op_swap,
    op_over,
    op_rot,
    op_nip,
    op_tuck,
    op_dup2,
    op_tor,
    op_fromr,
    op_rfetch,
    op_add,
    op_sub,
    op_mul,
    op_div,
    op_mod,
    op_neg,
    op_inc,
    op_dec,
    op_shl,
    op_shr,
    op_and,
    op_or,
    op_xor,
    op_eq,
    op_ne,
    op_lt,
    op_gt,
    op_le,
    op_ge,
    op_zeq,
    op_load,
    op_store,
    op_addstore,
    op_jmp,
    op_jz,
    op_call,
    op_ret,
    op_find,
    op_execute,
    op_hashmix,
};

uint32_t ForthVM::run(int32_t entry_pc) {
    return dispatch_branch(this, &code[entry_pc], dstack, rstack);
}

// Memory layout in VM RAM (int32_t cells):
//   0..15:      scratch globals (RNG state, temp vars)
//   100..2200:  Sieve flags array (N = 2000)
//   2500..2999: Quicksort array (N = 320)
//   3200..3343: Matrix A (12x12 = 144)
//   3400..3543: Matrix B (12x12 = 144)
//   3600..3743: Matrix C (12x12 = 144)
void build_benchmark_program(ForthVM& vm, int32_t& main_xt) {
    Assembler a(vm);

    constexpr int32_t G_RNG = 0;
    constexpr int32_t G_TMP0 = 1;
    constexpr int32_t G_TMP1 = 2;
    constexpr int32_t G_TMP2 = 3;
    constexpr int32_t G_TMP3 = 4;
    constexpr int32_t G_TMP4 = 5;
    constexpr int32_t G_TMP5 = 6;
    constexpr int32_t SIEVE_BASE = 100;
    constexpr int32_t SIEVE_N = 1600;
    constexpr int32_t QS_BASE = 2500;
    constexpr int32_t QS_N = 320;
    constexpr int32_t MAT_A = 3200;
    constexpr int32_t MAT_B = 3400;
    constexpr int32_t MAT_C = 3600;
    constexpr int32_t MAT_N = 12;

    // Word: NEXT-RNG ( -- rand32 )
    int32_t xt_rng = a.define_word("NEXT-RNG");
    {
        // s = s * 1664525 + 1013904223
        a.lit(G_RNG); a.emit(Op::LOAD);
        a.lit(1664525); a.emit(Op::MUL);
        a.lit(1013904223); a.emit(Op::ADD);
        a.emit(Op::DUP);
        a.lit(G_RNG); a.emit(Op::STORE);
        a.emit(Op::RET);
    }

    // Word: SIEVE ( -- checksum )
    a.define_word("SIEVE");
    {
        // Fill SIEVE_BASE[2..SIEVE_N-1] = 1
        a.lit(2);
        int32_t loop_init = a.here();
        a.emit(Op::DUP); a.lit(SIEVE_N); a.emit(Op::LT);
        int32_t jz_init_done = a.emit(Op::JZ, 0);
        a.lit(1); a.emit(Op::OVER); a.lit(SIEVE_BASE); a.emit(Op::ADD); a.emit(Op::STORE);
        a.emit(Op::INC);
        a.emit(Op::JMP, loop_init);
        a.patch(jz_init_done, a.here());
        a.emit(Op::DROP);

        // Outer p = 2; while p*p < SIEVE_N
        a.lit(2);
        int32_t loop_p = a.here();
        a.emit(Op::DUP); a.emit(Op::DUP); a.emit(Op::MUL); a.lit(SIEVE_N); a.emit(Op::LT);
        int32_t jz_p_done = a.emit(Op::JZ, 0);
        // if mem[SIEVE_BASE + p] != 0
        a.emit(Op::DUP); a.lit(SIEVE_BASE); a.emit(Op::ADD); a.emit(Op::LOAD);
        int32_t jz_not_prime = a.emit(Op::JZ, 0);
        // m = p * p; while m < SIEVE_N: mem[SIEVE_BASE + m] = 0; m += p
        a.emit(Op::DUP); a.emit(Op::DUP); a.emit(Op::MUL); // ( p m )
        int32_t loop_m = a.here();
        a.emit(Op::DUP); a.lit(SIEVE_N); a.emit(Op::LT);
        int32_t jz_m_done = a.emit(Op::JZ, 0);
        a.lit(0); a.emit(Op::OVER); a.lit(SIEVE_BASE); a.emit(Op::ADD); a.emit(Op::STORE);
        a.emit(Op::OVER); a.emit(Op::ADD); // m += p
        a.emit(Op::JMP, loop_m);
        a.patch(jz_m_done, a.here());
        a.emit(Op::DROP); // drop m
        a.patch(jz_not_prime, a.here());
        a.emit(Op::INC); // p++
        a.emit(Op::JMP, loop_p);
        a.patch(jz_p_done, a.here());
        a.emit(Op::DROP); // drop p

        // Sum/hash all primes ( acc i )
        a.lit(static_cast<int32_t>(2166136261u));
        a.lit(2);
        int32_t loop_sum = a.here();
        a.emit(Op::DUP); a.lit(SIEVE_N); a.emit(Op::LT);
        int32_t jz_sum_done = a.emit(Op::JZ, 0);
        a.emit(Op::DUP); a.lit(SIEVE_BASE); a.emit(Op::ADD); a.emit(Op::LOAD);
        int32_t jz_skip = a.emit(Op::JZ, 0);
        // ( acc i ) -> ( acc' i )
        a.emit(Op::SWAP); a.emit(Op::OVER); a.emit(Op::HASHMIX); a.emit(Op::SWAP);
        a.patch(jz_skip, a.here());
        a.emit(Op::INC);
        a.emit(Op::JMP, loop_sum);
        a.patch(jz_sum_done, a.here());
        a.emit(Op::DROP);
        a.emit(Op::RET);
    }

    // Word: SWAP-CELLS ( idx1 idx2 -- ) swaps mem[QS_BASE + idx1] and mem[QS_BASE + idx2]
    int32_t xt_swap_cells = a.define_word("SWAP-CELLS");
    {
        a.lit(QS_BASE); a.emit(Op::ADD); // ( idx1 addr2 )
        a.emit(Op::SWAP); a.lit(QS_BASE); a.emit(Op::ADD); // ( addr2 addr1 )
        a.emit(Op::DUP2); // ( addr2 addr1 addr2 addr1 )
        a.emit(Op::LOAD); // ( addr2 addr1 addr2 val1 )
        a.emit(Op::SWAP); a.emit(Op::LOAD); // ( addr2 addr1 val1 val2 )
        // Store val2 at addr1, val1 at addr2
        a.emit(Op::ROT); // ( addr2 val1 val2 addr1 )
        a.emit(Op::STORE); // ( addr2 val1 )
        a.emit(Op::SWAP); // ( val1 addr2 )
        a.emit(Op::STORE); // ( )
        a.emit(Op::RET);
    }

    // Word: PARTITION ( lo hi -- p ) Lomuto partition using G_TMP0..G_TMP3
    int32_t xt_partition = a.define_word("PARTITION");
    {
        // Save hi -> G_TMP0, lo -> G_TMP1
        a.lit(G_TMP0); a.emit(Op::STORE);
        a.lit(G_TMP1); a.emit(Op::STORE);
        // pivot = mem[QS_BASE + hi] -> G_TMP2
        a.lit(G_TMP0); a.emit(Op::LOAD); a.lit(QS_BASE); a.emit(Op::ADD); a.emit(Op::LOAD);
        a.lit(G_TMP2); a.emit(Op::STORE);
        // i = lo -> G_TMP3, j = lo on stack
        a.lit(G_TMP1); a.emit(Op::LOAD); a.emit(Op::DUP);
        a.lit(G_TMP3); a.emit(Op::STORE);
        int32_t loop_j = a.here();
        a.emit(Op::DUP); a.lit(G_TMP0); a.emit(Op::LOAD); a.emit(Op::LT);
        int32_t jz_done = a.emit(Op::JZ, 0);
        // if mem[QS_BASE + j] <= pivot
        a.emit(Op::DUP); a.lit(QS_BASE); a.emit(Op::ADD); a.emit(Op::LOAD);
        a.lit(G_TMP2); a.emit(Op::LOAD); a.emit(Op::LE);
        int32_t jz_no_swap = a.emit(Op::JZ, 0);
        // swap(i, j); i++
        a.lit(G_TMP3); a.emit(Op::LOAD); a.emit(Op::OVER); a.call(xt_swap_cells);
        a.lit(1); a.lit(G_TMP3); a.emit(Op::ADDSTORE);
        a.patch(jz_no_swap, a.here());
        a.emit(Op::INC);
        a.emit(Op::JMP, loop_j);
        a.patch(jz_done, a.here());
        a.emit(Op::DROP); // drop j
        // swap(i, hi); return i
        a.lit(G_TMP3); a.emit(Op::LOAD); a.lit(G_TMP0); a.emit(Op::LOAD); a.call(xt_swap_cells);
        a.lit(G_TMP3); a.emit(Op::LOAD);
        a.emit(Op::RET);
    }

    // Word: QSORT-REC ( lo hi -- ) recursive quicksort using return stack for saved bounds
    int32_t xt_qsort_rec = a.define_word("QSORT-REC");
    {
        // if lo >= hi return
        a.emit(Op::DUP2); a.emit(Op::LT);
        int32_t jz_base = a.emit(Op::JZ, 0);
        // Save lo, hi on return stack: >R (hi) >R (lo)
        a.emit(Op::DUP2);
        a.emit(Op::TOR); // hi on rstack
        a.emit(Op::TOR); // lo on rstack
        // Call partition(lo, hi) -> p
        a.call(xt_partition); // ( p ), R=[hi, lo]
        a.emit(Op::FROMR); // stack=( p lo ), R=[hi]
        a.emit(Op::OVER); a.emit(Op::DEC); // stack=( p lo p-1 ), R=[hi]
        // Move p to rstack above hi before recursing
        a.emit(Op::ROT); a.emit(Op::TOR); // stack=( lo p-1 ), R=[hi, p]
        a.call(xt_qsort_rec); // sorts [lo .. p-1]
        // Right call: ( p + 1, hi )
        a.emit(Op::FROMR); a.emit(Op::INC); // p+1
        a.emit(Op::FROMR); // hi
        a.call(xt_qsort_rec);
        a.emit(Op::RET);

        a.patch(jz_base, a.here());
        a.emit(Op::DROP); a.emit(Op::DROP);
        a.emit(Op::RET);
    }

    // Word: QSORT ( -- checksum ) populates QS_N random ints, sorts them, verifies sortedness & hashes
    a.define_word("QSORT");
    {
        a.lit(0);
        int32_t loop_fill = a.here();
        a.emit(Op::DUP); a.lit(QS_N); a.emit(Op::LT);
        int32_t jz_fill = a.emit(Op::JZ, 0);
        a.call(xt_rng); a.lit(16); a.emit(Op::SHR); a.lit(65535); a.emit(Op::AND);
        a.emit(Op::OVER); a.lit(QS_BASE); a.emit(Op::ADD); a.emit(Op::STORE);
        a.emit(Op::INC);
        a.emit(Op::JMP, loop_fill);
        a.patch(jz_fill, a.here());
        a.emit(Op::DROP);

        a.lit(0); a.lit(QS_N - 1);
        a.call(xt_qsort_rec);

        // Verify sorted and compute checksum: ( acc prev i )
        a.lit(static_cast<int32_t>(2166136261u));
        a.lit(-1);
        a.lit(0);
        int32_t loop_chk = a.here();
        a.emit(Op::DUP); a.lit(QS_N); a.emit(Op::LT);
        int32_t jz_chk = a.emit(Op::JZ, 0);
        // val = mem[QS_BASE + i]
        a.emit(Op::DUP); a.lit(QS_BASE); a.emit(Op::ADD); a.emit(Op::LOAD); // ( acc prev i val )
        // check prev <= val -> add 1 if ok else 999999 into hash
        a.emit(Op::ROT); // ( acc i val prev )
        a.emit(Op::OVER); // ( acc i val prev val )
        a.emit(Op::LE); // ( acc i val ok )
        int32_t jz_bad = a.emit(Op::JZ, 0);
        // mix val into acc: stack=( acc i val )
        a.emit(Op::ROT); // ( i val acc )
        a.emit(Op::OVER); // ( i val acc val )
        a.emit(Op::HASHMIX); // ( i val acc' )
        a.emit(Op::ROT); // ( val acc' i )
        a.emit(Op::ROT); // ( acc' i val )
        a.emit(Op::SWAP); // ( acc' val i )  -- val is new prev!
        int32_t jmp_next = a.emit(Op::JMP, 0);
        a.patch(jz_bad, a.here());
        // Unsorted sentinel
        a.emit(Op::DROP); a.emit(Op::DROP); a.emit(Op::DROP);
        a.lit(0xBAD5017);
        a.emit(Op::RET);
        a.patch(jmp_next, a.here());
        a.emit(Op::INC);
        a.emit(Op::JMP, loop_chk);
        a.patch(jz_chk, a.here());
        a.emit(Op::DROP); // drop i
        a.emit(Op::DROP); // drop prev
        a.emit(Op::RET);
    }

    // Word: MATMUL ( -- checksum ) 12x12 integer matrix multiply C = A * B
    a.define_word("MATMUL");
    {
        // Fill A and B (144 elements each)
        a.lit(0);
        int32_t loop_init = a.here();
        a.emit(Op::DUP); a.lit(MAT_N * MAT_N); a.emit(Op::LT);
        int32_t jz_init = a.emit(Op::JZ, 0);
        a.call(xt_rng); a.lit(255); a.emit(Op::AND); a.lit(128); a.emit(Op::SUB);
        a.emit(Op::OVER); a.lit(MAT_A); a.emit(Op::ADD); a.emit(Op::STORE);
        a.call(xt_rng); a.lit(255); a.emit(Op::AND); a.lit(128); a.emit(Op::SUB);
        a.emit(Op::OVER); a.lit(MAT_B); a.emit(Op::ADD); a.emit(Op::STORE);
        a.emit(Op::INC);
        a.emit(Op::JMP, loop_init);
        a.patch(jz_init, a.here());
        a.emit(Op::DROP);

        // Triple nested loop using G_TMP0 (i), G_TMP1 (j), G_TMP2 (k), G_TMP4 (sum), G_TMP5 (row_off)
        a.lit(0); a.lit(G_TMP0); a.emit(Op::STORE);
        int32_t loop_i = a.here();
        a.lit(G_TMP0); a.emit(Op::LOAD); a.lit(MAT_N); a.emit(Op::LT);
        int32_t jz_i = a.emit(Op::JZ, 0);

        a.lit(G_TMP0); a.emit(Op::LOAD); a.lit(MAT_N); a.emit(Op::MUL);
        a.lit(G_TMP5); a.emit(Op::STORE);

        a.lit(0); a.lit(G_TMP1); a.emit(Op::STORE);
        int32_t loop_j = a.here();
        a.lit(G_TMP1); a.emit(Op::LOAD); a.lit(MAT_N); a.emit(Op::LT);
        int32_t jz_j = a.emit(Op::JZ, 0);

        a.lit(0); a.lit(G_TMP4); a.emit(Op::STORE);
        a.lit(0); a.lit(G_TMP2); a.emit(Op::STORE);
        int32_t loop_k = a.here();
        a.lit(G_TMP2); a.emit(Op::LOAD); a.lit(MAT_N); a.emit(Op::LT);
        int32_t jz_k = a.emit(Op::JZ, 0);

        // A[i*N + k] * B[k*N + j]
        a.lit(G_TMP5); a.emit(Op::LOAD); a.lit(G_TMP2); a.emit(Op::LOAD); a.emit(Op::ADD);
        a.lit(MAT_A); a.emit(Op::ADD); a.emit(Op::LOAD);

        a.lit(G_TMP2); a.emit(Op::LOAD); a.lit(MAT_N); a.emit(Op::MUL);
        a.lit(G_TMP1); a.emit(Op::LOAD); a.emit(Op::ADD);
        a.lit(MAT_B); a.emit(Op::ADD); a.emit(Op::LOAD);

        a.emit(Op::MUL);
        a.lit(G_TMP4); a.emit(Op::ADDSTORE);

        a.lit(1); a.lit(G_TMP2); a.emit(Op::ADDSTORE);
        a.emit(Op::JMP, loop_k);
        a.patch(jz_k, a.here());

        // C[i*N + j] = sum
        a.lit(G_TMP4); a.emit(Op::LOAD);
        a.lit(G_TMP5); a.emit(Op::LOAD); a.lit(G_TMP1); a.emit(Op::LOAD); a.emit(Op::ADD);
        a.lit(MAT_C); a.emit(Op::ADD); a.emit(Op::STORE);

        a.lit(1); a.lit(G_TMP1); a.emit(Op::ADDSTORE);
        a.emit(Op::JMP, loop_j);
        a.patch(jz_j, a.here());

        a.lit(1); a.lit(G_TMP0); a.emit(Op::ADDSTORE);
        a.emit(Op::JMP, loop_i);
        a.patch(jz_i, a.here());

        // Hash matrix C
        a.lit(static_cast<int32_t>(2166136261u));
        a.lit(0);
        int32_t loop_hc = a.here();
        a.emit(Op::DUP); a.lit(MAT_N * MAT_N); a.emit(Op::LT);
        int32_t jz_hc = a.emit(Op::JZ, 0);
        a.emit(Op::DUP); a.lit(MAT_C); a.emit(Op::ADD); a.emit(Op::LOAD); // ( acc idx val )
        a.emit(Op::ROT); // ( idx val acc )
        a.emit(Op::SWAP); // ( idx acc val )
        a.emit(Op::HASHMIX); // ( idx acc' )
        a.emit(Op::SWAP); // ( acc' idx )
        a.emit(Op::INC);
        a.emit(Op::JMP, loop_hc);
        a.patch(jz_hc, a.here());
        a.emit(Op::DROP);
        a.emit(Op::RET);
    }

    // Word: MAIN ( -- final_checksum ) dynamically finds & executes SIEVE, QSORT, MATMUL
    main_xt = a.define_word("MAIN");
    {
        // Seed RNG
        a.lit(0x1234567); a.lit(G_RNG); a.emit(Op::STORE);
        a.lit(static_cast<int32_t>(2166136261u)); // acc

        // Dynamic dictionary lookup + EXECUTE for SIEVE
        a.emit(Op::FIND, static_cast<int32_t>(fnv1a_cstr("SIEVE")));
        a.emit(Op::EXECUTE);
        a.emit(Op::HASHMIX);

        // Dynamic dictionary lookup + EXECUTE for QSORT (twice with advancing RNG)
        a.emit(Op::FIND, static_cast<int32_t>(fnv1a_cstr("QSORT")));
        a.emit(Op::EXECUTE);
        a.emit(Op::HASHMIX);

        a.emit(Op::FIND, static_cast<int32_t>(fnv1a_cstr("QSORT")));
        a.emit(Op::EXECUTE);
        a.emit(Op::HASHMIX);

        // Dynamic dictionary lookup + EXECUTE for MATMUL (twice)
        a.emit(Op::FIND, static_cast<int32_t>(fnv1a_cstr("MATMUL")));
        a.emit(Op::EXECUTE);
        a.emit(Op::HASHMIX);

        a.emit(Op::FIND, static_cast<int32_t>(fnv1a_cstr("MATMUL")));
        a.emit(Op::EXECUTE);
        a.emit(Op::HASHMIX);

        // Verify negative dictionary lookup returns -1 and mix it
        a.emit(Op::FIND, static_cast<int32_t>(fnv1a_cstr("NONEXISTENT")));
        a.emit(Op::HASHMIX);

        a.emit(Op::HALT);
    }
}

} // namespace forth
