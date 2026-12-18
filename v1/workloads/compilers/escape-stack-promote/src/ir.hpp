#pragma once

#include <stdint.h>
#include <stddef.h>

namespace escape {

enum class EscapeState : uint8_t {
    NoEscape = 0,
    ArgEscape = 1,
    GlobalEscape = 2,
};

inline EscapeState join_escape(EscapeState a, EscapeState b) {
    return static_cast<uint8_t>(a) >= static_cast<uint8_t>(b) ? a : b;
}

enum class OpCode : uint8_t {
    Alloc = 1,
    StackAlloc,
    ScalarReplaced,
    Copy,
    Phi,
    FieldStore,
    FieldLoad,
    GlobalStore,
    ReturnPtr,
    CallPure,
    CallEscape,
};

struct Instruction {
    OpCode op;
    int32_t dst;
    int32_t src1;
    int32_t src2;
    int32_t field;
    int32_t size_words;
    EscapeState inferred_escape;
};

static constexpr int32_t kMaxVars = 64;
static constexpr int32_t kMaxInsts = 128;

struct Procedure {
    int32_t num_vars = 0;
    int32_t num_args = 0;
    int32_t num_insts = 0;
    Instruction insts[kMaxInsts]{};

    int32_t emit(OpCode op, int32_t dst, int32_t s1, int32_t s2, int32_t field, int32_t words) {
        if (num_insts >= kMaxInsts) return -1;
        int32_t idx = num_insts++;
        insts[idx] = Instruction{op, dst, s1, s2, field, words, EscapeState::NoEscape};
        return idx;
    }
};

} // namespace escape
