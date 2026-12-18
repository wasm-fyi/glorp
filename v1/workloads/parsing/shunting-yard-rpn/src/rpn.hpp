#ifndef SHUNTING_YARD_RPN_HPP
#define SHUNTING_YARD_RPN_HPP

#include <stddef.h>
#include <stdint.h>

enum class OpCode : uint8_t {
    PUSH_CONST = 1,
    PUSH_VAR   = 2,
    NEG        = 3,  // unary -
    POS        = 4,  // unary +
    NOT        = 5,  // unary !
    POW        = 6,  // ^ (right-assoc)
    MUL        = 7,
    DIV        = 8,
    MOD        = 9,
    ADD        = 10,
    SUB        = 11,
    LT         = 12,
    LE         = 13,
    GT         = 14,
    GE         = 15,
    EQ         = 16,
    NE         = 17,
    AND        = 18, // &&
    OR         = 19, // ||
    CALL       = 20  // funcId + argc
};

enum class FuncId : uint8_t {
    F_ABS    = 0,
    F_SQRT   = 1,
    F_SIN    = 2,
    F_COS    = 3,
    F_FLOOR  = 4,
    F_CEIL   = 5,
    F_POW    = 6,
    F_MIN    = 7,
    F_MAX    = 8,
    F_SUM    = 9,
    F_CLAMP  = 10,
    F_FMA    = 11,
    F_SELECT = 12,
    F_PI     = 13
};

struct RpnInstr {
    OpCode op;
    uint8_t arg0; // var index or FuncId
    uint8_t argc; // for CALL
    double imm;   // for PUSH_CONST
};

struct RpnProgram {
    static constexpr size_t MAX_INSTRS = 512;
    RpnInstr code[MAX_INSTRS];
    size_t len;
};

struct VarBinding {
    const char *name;
    double value;
};

bool compile_infix_to_rpn(const char *expr, const VarBinding *vars, size_t nvars, RpnProgram *out);
bool eval_rpn(const RpnProgram *prog, const VarBinding *vars, size_t nvars, double *out_val);
uint64_t hash_rpn_bytecode(const RpnProgram *prog);

#endif
