#include "rpn.hpp"
#include <ctype.h>
#include <math.h>
#include <stdlib.h>
#include <string.h>

namespace {

enum class StackKind : uint8_t {
    LPAREN,
    FUNC,
    OP
};

struct OpEntry {
    StackKind kind;
    OpCode op;
    FuncId func;
    uint8_t arity;
    bool has_arg; // tracks empty arg list like pi() vs f(a, b)
};

static int op_precedence(OpCode op) {
    switch (op) {
        case OpCode::OR:  return 1;
        case OpCode::AND: return 2;
        case OpCode::EQ:
        case OpCode::NE:  return 3;
        case OpCode::LT:
        case OpCode::LE:
        case OpCode::GT:
        case OpCode::GE:  return 4;
        case OpCode::ADD:
        case OpCode::SUB: return 5;
        case OpCode::MUL:
        case OpCode::DIV:
        case OpCode::MOD: return 6;
        case OpCode::NEG:
        case OpCode::POS:
        case OpCode::NOT: return 7;
        case OpCode::POW: return 8;
        default: return 0;
    }
}

static bool op_right_assoc(OpCode op) {
    return op == OpCode::POW || op == OpCode::NEG || op == OpCode::POS || op == OpCode::NOT;
}

static bool lookup_func(const char *s, size_t len, FuncId *out_id) {
    struct Entry { const char *name; FuncId id; };
    static const Entry kFuncs[] = {
        {"abs",    FuncId::F_ABS},
        {"sqrt",   FuncId::F_SQRT},
        {"sin",    FuncId::F_SIN},
        {"cos",    FuncId::F_COS},
        {"floor",  FuncId::F_FLOOR},
        {"ceil",   FuncId::F_CEIL},
        {"pow",    FuncId::F_POW},
        {"min",    FuncId::F_MIN},
        {"max",    FuncId::F_MAX},
        {"sum",    FuncId::F_SUM},
        {"clamp",  FuncId::F_CLAMP},
        {"fma",    FuncId::F_FMA},
        {"select", FuncId::F_SELECT},
        {"pi",     FuncId::F_PI},
    };
    for (const auto &e : kFuncs) {
        if (strlen(e.name) == len && memcmp(e.name, s, len) == 0) {
            *out_id = e.id;
            return true;
        }
    }
    return false;
}

static bool valid_arity(FuncId f, uint8_t argc) {
    switch (f) {
        case FuncId::F_PI:     return argc == 0;
        case FuncId::F_ABS:
        case FuncId::F_SQRT:
        case FuncId::F_SIN:
        case FuncId::F_COS:
        case FuncId::F_FLOOR:
        case FuncId::F_CEIL:   return argc == 1;
        case FuncId::F_POW:    return argc == 2;
        case FuncId::F_MIN:
        case FuncId::F_MAX:
        case FuncId::F_SUM:    return argc >= 1;
        case FuncId::F_CLAMP:
        case FuncId::F_FMA:
        case FuncId::F_SELECT: return argc == 3;
    }
    return false;
}

static bool emit(RpnProgram *out, RpnInstr ins) {
    if (out->len >= RpnProgram::MAX_INSTRS) return false;
    out->code[out->len++] = ins;
    return true;
}

} // namespace

bool compile_infix_to_rpn(const char *expr, const VarBinding *vars, size_t nvars, RpnProgram *out) {
    out->len = 0;
    constexpr size_t STACK_CAP = 128;
    OpEntry op_stack[STACK_CAP];
    size_t sp = 0;

    // Mark nearest enclosing FUNC frame as having an argument
    auto mark_func_arg = [&]() {
        for (size_t i = sp; i > 0; i--) {
            if (op_stack[i - 1].kind == StackKind::FUNC) {
                op_stack[i - 1].has_arg = true;
                break;
            }
            if (op_stack[i - 1].kind == StackKind::LPAREN) break;
        }
    };

    const char *p = expr;
    bool expect_operand = true;

    while (*p) {
        while (isspace(static_cast<unsigned char>(*p))) p++;
        if (!*p) break;

        // Number literal
        if (isdigit(static_cast<unsigned char>(*p)) || (*p == '.' && isdigit(static_cast<unsigned char>(p[1])))) {
            if (!expect_operand) return false;
            char *endp = nullptr;
            double v = strtod(p, &endp);
            if (endp == p) return false;
            p = endp;
            mark_func_arg();
            if (!emit(out, RpnInstr{OpCode::PUSH_CONST, 0, 0, v})) return false;
            expect_operand = false;
            continue;
        }

        // Identifier (function or variable or boolean literal)
        if (isalpha(static_cast<unsigned char>(*p)) || *p == '_') {
            if (!expect_operand) return false;
            const char *start = p;
            while (isalnum(static_cast<unsigned char>(*p)) || *p == '_') p++;
            size_t len = static_cast<size_t>(p - start);

            const char *q = p;
            while (isspace(static_cast<unsigned char>(*q))) q++;

            if (*q == '(') {
                FuncId fid = FuncId::F_ABS;
                if (!lookup_func(start, len, &fid)) return false;
                if (sp >= STACK_CAP) return false;
                mark_func_arg();
                op_stack[sp++] = OpEntry{StackKind::FUNC, OpCode::CALL, fid, 0, false};
                p = q + 1;
                expect_operand = true;
                continue;
            }

            mark_func_arg();
            if (len == 4 && memcmp(start, "true", 4) == 0) {
                if (!emit(out, RpnInstr{OpCode::PUSH_CONST, 0, 0, 1.0})) return false;
            } else if (len == 5 && memcmp(start, "false", 5) == 0) {
                if (!emit(out, RpnInstr{OpCode::PUSH_CONST, 0, 0, 0.0})) return false;
            } else {
                bool found = false;
                for (size_t i = 0; i < nvars; i++) {
                    if (strlen(vars[i].name) == len && memcmp(vars[i].name, start, len) == 0) {
                        if (!emit(out, RpnInstr{OpCode::PUSH_VAR, static_cast<uint8_t>(i), 0, 0.0})) return false;
                        found = true;
                        break;
                    }
                }
                if (!found) return false;
            }
            expect_operand = false;
            continue;
        }

        if (*p == '(') {
            if (!expect_operand) return false;
            if (sp >= STACK_CAP) return false;
            mark_func_arg();
            op_stack[sp++] = OpEntry{StackKind::LPAREN, OpCode::ADD, FuncId::F_ABS, 0, false};
            p++;
            expect_operand = true;
            continue;
        }

        if (*p == ',') {
            if (expect_operand) return false;
            bool found_func = false;
            while (sp > 0) {
                if (op_stack[sp - 1].kind == StackKind::FUNC) {
                    op_stack[sp - 1].arity++;
                    found_func = true;
                    break;
                }
                if (op_stack[sp - 1].kind == StackKind::LPAREN) return false;
                if (!emit(out, RpnInstr{op_stack[sp - 1].op, 0, 0, 0.0})) return false;
                sp--;
            }
            if (!found_func) return false;
            p++;
            expect_operand = true;
            continue;
        }

        if (*p == ')') {
            bool matched = false;
            while (sp > 0) {
                OpEntry top = op_stack[--sp];
                if (top.kind == StackKind::LPAREN) {
                    if (expect_operand) return false;
                    matched = true;
                    break;
                }
                if (top.kind == StackKind::FUNC) {
                    uint8_t argc = top.has_arg ? static_cast<uint8_t>(top.arity + 1) : 0;
                    if (argc == 0 && !expect_operand) return false;
                    if (argc > 0 && expect_operand) return false;
                    if (!valid_arity(top.func, argc)) return false;
                    if (!emit(out, RpnInstr{OpCode::CALL, static_cast<uint8_t>(top.func), argc, 0.0})) return false;
                    matched = true;
                    break;
                }
                if (!emit(out, RpnInstr{top.op, 0, 0, 0.0})) return false;
            }
            if (!matched) return false;
            p++;
            expect_operand = false;
            continue;
        }

        // Operators
        OpCode op = OpCode::ADD;
        bool is_unary = false;
        if (*p == '-' && expect_operand) {
            op = OpCode::NEG;
            is_unary = true;
            p++;
        } else if (*p == '+' && expect_operand) {
            op = OpCode::POS;
            is_unary = true;
            p++;
        } else if (*p == '!' && p[1] != '=' && expect_operand) {
            op = OpCode::NOT;
            is_unary = true;
            p++;
        } else {
            if (expect_operand) return false;
            if (*p == '&' && p[1] == '&') { op = OpCode::AND; p += 2; }
            else if (*p == '|' && p[1] == '|') { op = OpCode::OR; p += 2; }
            else if (*p == '=' && p[1] == '=') { op = OpCode::EQ; p += 2; }
            else if (*p == '!' && p[1] == '=') { op = OpCode::NE; p += 2; }
            else if (*p == '<' && p[1] == '=') { op = OpCode::LE; p += 2; }
            else if (*p == '>' && p[1] == '=') { op = OpCode::GE; p += 2; }
            else if (*p == '<') { op = OpCode::LT; p++; }
            else if (*p == '>') { op = OpCode::GT; p++; }
            else if (*p == '+') { op = OpCode::ADD; p++; }
            else if (*p == '-') { op = OpCode::SUB; p++; }
            else if (*p == '*') { op = OpCode::MUL; p++; }
            else if (*p == '/') { op = OpCode::DIV; p++; }
            else if (*p == '%') { op = OpCode::MOD; p++; }
            else if (*p == '^') { op = OpCode::POW; p++; }
            else return false;
        }

        int prec = op_precedence(op);
        bool rassoc = op_right_assoc(op);
        while (sp > 0 && op_stack[sp - 1].kind == StackKind::OP) {
            int top_prec = op_precedence(op_stack[sp - 1].op);
            if ((!rassoc && prec <= top_prec) || (rassoc && prec < top_prec)) {
                if (!emit(out, RpnInstr{op_stack[sp - 1].op, 0, 0, 0.0})) return false;
                sp--;
            } else {
                break;
            }
        }
        if (sp >= STACK_CAP) return false;
        op_stack[sp++] = OpEntry{StackKind::OP, op, FuncId::F_ABS, 0, false};
        expect_operand = true;
        (void)is_unary;
    }

    if (expect_operand) return false;
    while (sp > 0) {
        OpEntry top = op_stack[--sp];
        if (top.kind != StackKind::OP) return false;
        if (!emit(out, RpnInstr{top.op, 0, 0, 0.0})) return false;
    }
    return out->len > 0;
}

bool eval_rpn(const RpnProgram *prog, const VarBinding *vars, size_t nvars, double *out_val) {
    constexpr size_t VSTACK_CAP = 128;
    double st[VSTACK_CAP];
    size_t sp = 0;

    for (size_t i = 0; i < prog->len; i++) {
        const RpnInstr &ins = prog->code[i];
        switch (ins.op) {
            case OpCode::PUSH_CONST:
                if (sp >= VSTACK_CAP) return false;
                st[sp++] = ins.imm;
                break;
            case OpCode::PUSH_VAR:
                if (sp >= VSTACK_CAP || ins.arg0 >= nvars) return false;
                st[sp++] = vars[ins.arg0].value;
                break;
            case OpCode::NEG:
                if (sp < 1) return false;
                st[sp - 1] = -st[sp - 1];
                break;
            case OpCode::POS:
                if (sp < 1) return false;
                break;
            case OpCode::NOT:
                if (sp < 1) return false;
                st[sp - 1] = (st[sp - 1] == 0.0) ? 1.0 : 0.0;
                break;
            case OpCode::POW: {
                if (sp < 2) return false;
                double b = st[--sp];
                st[sp - 1] = pow(st[sp - 1], b);
                break;
            }
            case OpCode::MUL: {
                if (sp < 2) return false;
                double b = st[--sp];
                st[sp - 1] *= b;
                break;
            }
            case OpCode::DIV: {
                if (sp < 2) return false;
                double b = st[--sp];
                st[sp - 1] /= b;
                break;
            }
            case OpCode::MOD: {
                if (sp < 2) return false;
                double b = st[--sp];
                st[sp - 1] = fmod(st[sp - 1], b);
                break;
            }
            case OpCode::ADD: {
                if (sp < 2) return false;
                double b = st[--sp];
                st[sp - 1] += b;
                break;
            }
            case OpCode::SUB: {
                if (sp < 2) return false;
                double b = st[--sp];
                st[sp - 1] -= b;
                break;
            }
            case OpCode::LT: {
                if (sp < 2) return false;
                double b = st[--sp];
                st[sp - 1] = (st[sp - 1] < b) ? 1.0 : 0.0;
                break;
            }
            case OpCode::LE: {
                if (sp < 2) return false;
                double b = st[--sp];
                st[sp - 1] = (st[sp - 1] <= b) ? 1.0 : 0.0;
                break;
            }
            case OpCode::GT: {
                if (sp < 2) return false;
                double b = st[--sp];
                st[sp - 1] = (st[sp - 1] > b) ? 1.0 : 0.0;
                break;
            }
            case OpCode::GE: {
                if (sp < 2) return false;
                double b = st[--sp];
                st[sp - 1] = (st[sp - 1] >= b) ? 1.0 : 0.0;
                break;
            }
            case OpCode::EQ: {
                if (sp < 2) return false;
                double b = st[--sp];
                st[sp - 1] = (st[sp - 1] == b) ? 1.0 : 0.0;
                break;
            }
            case OpCode::NE: {
                if (sp < 2) return false;
                double b = st[--sp];
                st[sp - 1] = (st[sp - 1] != b) ? 1.0 : 0.0;
                break;
            }
            case OpCode::AND: {
                if (sp < 2) return false;
                double b = st[--sp];
                st[sp - 1] = (st[sp - 1] != 0.0 && b != 0.0) ? 1.0 : 0.0;
                break;
            }
            case OpCode::OR: {
                if (sp < 2) return false;
                double b = st[--sp];
                st[sp - 1] = (st[sp - 1] != 0.0 || b != 0.0) ? 1.0 : 0.0;
                break;
            }
            case OpCode::CALL: {
                uint8_t argc = ins.argc;
                if (sp < argc) return false;
                size_t base = sp - argc;
                FuncId fid = static_cast<FuncId>(ins.arg0);
                double res = 0.0;
                switch (fid) {
                    case FuncId::F_PI:     res = 3.14159265358979323846; break;
                    case FuncId::F_ABS:    res = fabs(st[base]); break;
                    case FuncId::F_SQRT:   res = sqrt(st[base]); break;
                    case FuncId::F_SIN:    res = sin(st[base]); break;
                    case FuncId::F_COS:    res = cos(st[base]); break;
                    case FuncId::F_FLOOR:  res = floor(st[base]); break;
                    case FuncId::F_CEIL:   res = ceil(st[base]); break;
                    case FuncId::F_POW:    res = pow(st[base], st[base + 1]); break;
                    case FuncId::F_MIN: {
                        res = st[base];
                        for (uint8_t k = 1; k < argc; k++) if (st[base + k] < res) res = st[base + k];
                        break;
                    }
                    case FuncId::F_MAX: {
                        res = st[base];
                        for (uint8_t k = 1; k < argc; k++) if (st[base + k] > res) res = st[base + k];
                        break;
                    }
                    case FuncId::F_SUM: {
                        res = 0.0;
                        for (uint8_t k = 0; k < argc; k++) res += st[base + k];
                        break;
                    }
                    case FuncId::F_CLAMP: {
                        double x = st[base], lo = st[base + 1], hi = st[base + 2];
                        res = (x < lo) ? lo : ((x > hi) ? hi : x);
                        break;
                    }
                    case FuncId::F_FMA:
                        res = st[base] * st[base + 1] + st[base + 2];
                        break;
                    case FuncId::F_SELECT:
                        res = (st[base] != 0.0) ? st[base + 1] : st[base + 2];
                        break;
                }
                sp = base;
                if (sp >= VSTACK_CAP) return false;
                st[sp++] = res;
                break;
            }
        }
    }
    if (sp != 1) return false;
    *out_val = st[0];
    return true;
}

uint64_t hash_rpn_bytecode(const RpnProgram *prog) {
    uint64_t h = 14695981039346656037ULL;
    for (size_t i = 0; i < prog->len; i++) {
        h ^= static_cast<uint64_t>(prog->code[i].op);
        h *= 1099511628211ULL;
        h ^= static_cast<uint64_t>(prog->code[i].arg0) | (static_cast<uint64_t>(prog->code[i].argc) << 8);
        h *= 1099511628211ULL;
        if (prog->code[i].op == OpCode::PUSH_CONST) {
            uint64_t bits = 0;
            memcpy(&bits, &prog->code[i].imm, sizeof(bits));
            h ^= bits;
            h *= 1099511628211ULL;
        }
    }
    return h;
}
