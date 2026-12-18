#ifndef GLORP_FORTH_VM_HPP
#define GLORP_FORTH_VM_HPP

#include <stdint.h>
#include <stddef.h>

namespace forth {

enum class Op : uint8_t {
    HALT = 0,
    LIT,
    DUP,
    DROP,
    SWAP,
    OVER,
    ROT,
    NIP,
    TUCK,
    DUP2,
    TOR,      // >R
    FROMR,    // R>
    RFETCH,   // R@
    ADD,
    SUB,
    MUL,
    DIV,
    MOD,
    NEG,
    INC,
    DEC,
    SHL,
    SHR,
    AND,
    OR,
    XOR,
    EQ,
    NE,
    LT,
    GT,
    LE,
    GE,
    ZEQ,
    LOAD,     // @
    STORE,    // !
    ADDSTORE, // +!
    JMP,
    JZ,
    CALL,
    RET,
    FIND,     // lookup dictionary word by hash -> xt
    EXECUTE,  // call xt from data stack
    HASHMIX,  // (acc val -- acc') FNV-1a mix
    COUNT
};

struct Cell {
    Op op;
    int32_t imm;
};

struct DictEntry {
    uint32_t name_hash;
    int32_t xt;         // bytecode index
    int32_t prev;       // linked-list index (-1 = end)
    uint32_t name_len;
};

constexpr size_t CODE_CAP = 2048;
constexpr size_t MEM_CAP = 8192;
constexpr size_t STACK_CAP = 512;
constexpr size_t DICT_CAP = 64;

struct ForthVM {
    Cell code[CODE_CAP];
    int32_t code_len;

    int32_t mem[MEM_CAP];
    int32_t dstack[STACK_CAP];
    int32_t rstack[STACK_CAP];

    DictEntry dict[DICT_CAP];
    int32_t dict_count;
    int32_t dict_head;

    uint32_t steps;
    uint32_t branches;
    uint32_t result;

    void reset();
    int32_t add_word(const char* name, int32_t xt);
    int32_t find_word_by_hash(uint32_t h) const;
    uint32_t run(int32_t entry_pc);
};

constexpr uint32_t fnv1a_cstr(const char* s) {
    uint32_t h = 2166136261u;
    while (*s != '\0') {
        h ^= static_cast<uint8_t>(*s++);
        h *= 16777619u;
    }
    return h;
}

class Assembler {
public:
    explicit Assembler(ForthVM& vm) : vm_(vm) {}

    int32_t here() const { return vm_.code_len; }

    int32_t define_word(const char* name) {
        int32_t xt = here();
        vm_.add_word(name, xt);
        return xt;
    }

    int32_t emit(Op op, int32_t imm = 0) {
        int32_t idx = vm_.code_len++;
        vm_.code[idx] = Cell{op, imm};
        return idx;
    }

    void patch(int32_t idx, int32_t target) {
        vm_.code[idx].imm = target;
    }

    void lit(int32_t v) { emit(Op::LIT, v); }
    void call(int32_t xt) { emit(Op::CALL, xt); }

private:
    ForthVM& vm_;
};

void build_benchmark_program(ForthVM& vm, int32_t& main_xt);

} // namespace forth

#endif
