#pragma once
#include "heap.hpp"
#include "bitstring.hpp"

namespace beam {

static constexpr uint32_t MAX_X_REGS = 16;
static constexpr uint32_t MAX_Y_STACK = 256;
static constexpr uint32_t MAX_MAILBOX = 128;
static constexpr uint32_t MAX_PROCS = 64;
static constexpr uint32_t MAX_CODE = 2048;
static constexpr int32_t  REDS_PER_SLICE = 24;

enum ArgKind : uint8_t {
    ARG_X = 0,
    ARG_Y = 1,
    ARG_INT = 2,
    ARG_ATOM = 3,
    ARG_NIL = 4,
    ARG_PID = 5
};

struct Arg {
    ArgKind kind;
    int32_t val;
};

inline Arg rx(int32_t i) { return {ARG_X, i}; }
inline Arg ry(int32_t i) { return {ARG_Y, i}; }
inline Arg ri(int32_t v) { return {ARG_INT, v}; }
inline Arg ra(int32_t id) { return {ARG_ATOM, id}; }
inline Arg rnil() { return {ARG_NIL, 0}; }

enum Op : uint8_t {
    OP_NOP = 0,
    OP_MOVE,            // a -> b
    OP_ALLOCATE,        // imm = frame_size (pushes cp + imm nil slots)
    OP_DEALLOCATE,      // imm = frame_size (pops imm slots + restores cp)
    OP_CALL,            // imm = target_ip
    OP_CALL_LAST,       // imm = target_ip, a.val = dealloc_n
    OP_RETURN,
    OP_MAKE_FUN,        // imm = entry_ip, a = arity, b = num_free (frees in X0..), dst = X0
    OP_CALL_FUN,        // imm = arity (fun in X[arity], args in X[0..arity-1])
    OP_JUMP,            // imm = target_ip
    OP_BIF_ADD,         // a + b -> dst(c)
    OP_BIF_SUB,         // a - b -> dst(c)
    OP_BIF_MUL,         // a * b -> dst(c)
    OP_BIF_DIV,         // a / b -> dst(c)
    OP_BIF_REM,         // a % b -> dst(c)
    OP_BIF_BAND,        // a & b -> dst(c)
    OP_BIF_BOR,         // a | b -> dst(c)
    OP_BIF_BXOR,        // a ^ b -> dst(c)
    OP_IS_EQ,           // if a != b jump imm
    OP_IS_NE,           // if a == b jump imm
    OP_IS_LT,           // if !(a < b) jump imm
    OP_IS_GE,           // if !(a >= b) jump imm
    OP_IS_INTEGER,      // if !is_small(a) jump imm
    OP_IS_TUPLE,        // if !is_tuple(a) jump imm
    OP_TEST_ARITY,      // if tuple_arity(a) != b.val jump imm
    OP_IS_NONEMPTY_LIST,// if !is_cons(a) jump imm
    OP_IS_NIL,          // if !is_nil(a) jump imm
    OP_IS_BINARY,       // if !is_binary(a) jump imm
    OP_PUT_LIST,        // cons(a, b) -> c
    OP_GET_LIST,        // a -> hd=b, tl=c
    OP_PUT_TUPLE,       // imm = arity, dst = a (allocates tuple)
    OP_PUT_ELEM,        // tuple=a, idx=b.val, val=c
    OP_GET_TUPLE_ELEM,  // tuple=a, idx=b.val -> dst(c)
    OP_BS_INIT_BITS,    // bit_len=a -> dst(c) (also sets active build bin)
    OP_BS_PUT_INT,      // bit_pos=a.val, bits=b.val, val=c, imm=flags
    OP_BS_PUT_BIN,      // bit_pos=a.val, bits=b.val, src_bin=c
    OP_BS_START_MATCH,  // src=a -> match_ctx=c, fail=imm
    OP_BS_GET_INT,      // match=a, bits=b.val, dst=c, imm=(flags<<24)|fail_ip
    OP_BS_GET_BIN,      // match=a, bits=b (int or reg), dst=c, imm=fail_ip
    OP_BS_SKIP_BITS,    // match=a, bits=b.val, imm=fail_ip
    OP_BS_TEST_TAIL,    // match=a, rem_bits=b.val, imm=fail_ip
    OP_SELF,            // self pid -> a
    OP_SPAWN,           // imm = entry_ip, a.val = num_args (in X0..), dst = b
    OP_SEND,            // pid=a, msg=b
    OP_LOOP_REC,        // if empty/end jump imm; else X0 = mailbox[save_pos]
    OP_LOOP_REC_END,    // save_pos++, jump imm
    OP_REMOVE_MSG,      // pop mailbox[save_pos], save_pos = 0
    OP_WAIT,            // pc = imm, status = WAITING
    OP_EXIT             // imm = reason/atom
};

struct Instr {
    Op op;
    Arg a;
    Arg b;
    Arg c;
    int32_t imm;
};

enum ProcStatus : uint8_t {
    PROC_FREE = 0,
    PROC_RUNNABLE = 1,
    PROC_WAITING = 2,
    PROC_EXITED = 3
};

struct PCB {
    uint32_t pid;
    ProcStatus status;
    uint32_t pc;
    uint32_t cp;
    int32_t reds;
    uint64_t total_reds;
    uint32_t preempts;

    Term x[MAX_X_REGS];
    Term y_stack[MAX_Y_STACK];
    uint32_t sp;
    uint32_t frame_size;

    Term mailbox[MAX_MAILBOX];
    uint32_t mb_len;
    uint32_t save_pos;
    Term bs_build_bin;
    Term exit_reason;
    Term result;

    ProcHeap heap;
};

class BeamVM {
public:
    Instr code[MAX_CODE];
    uint32_t code_len;

    PCB procs[MAX_PROCS];
    uint32_t num_procs;

    uint32_t runq[MAX_PROCS * 4];
    uint32_t rq_head;
    uint32_t rq_tail;
    uint32_t rq_count;

    uint64_t total_steps;
    uint64_t total_messages;
    uint64_t total_preemptions;

    void reset();
    uint32_t emit(Op op, Arg a = {}, Arg b = {}, Arg c = {}, int32_t imm = 0);
    void patch_imm(uint32_t idx, int32_t imm);

    uint32_t spawn_proc(uint32_t entry_ip, const Term* args, uint32_t num_args, const ProcHeap* parent_heap, uint32_t heap_words = 256);
    void enqueue_pid(uint32_t pid);
    uint32_t dequeue_pid();

    bool run(uint64_t max_steps = 500000ULL);
    uint64_t hash_vm_state(uint64_t seed) const;

private:
    Term read_arg(const PCB& p, const Arg& a) const;
    void write_arg(PCB& p, const Arg& dst, Term val);
    void ensure_heap_proc(PCB& p, uint32_t words);
    bool step_proc(PCB& p);
};

} // namespace beam
