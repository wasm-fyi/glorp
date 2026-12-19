#include "michelson.h"

static MichType make_ty(uint8_t k, uint8_t car, uint8_t cdr) {
    MichType t;
    t.kind = k;
    t.car_kind = car;
    t.cdr_kind = cdr;
    t.pad = 0;
    return t;
}

uint32_t mich_typecheck(const MichProgram *prog) {
    MichType stk[64];
    int32_t sp = 0;
    uint32_t sig = 0x811c9dc5u;

    for (int32_t i = 0; i < prog->len; i++) {
        const MichInsn *in = &prog->insns[i];
        int32_t op = in->op;
        int32_t arg = in->arg;

        if (op == MOP_PUSH_INT) {
            if (sp < 64) stk[sp++] = make_ty(TY_INT, 0, 0);
        } else if (op == MOP_PUSH_MUTEZ) {
            if (sp < 64) stk[sp++] = make_ty(TY_MUTEZ, 0, 0);
        } else if (op == MOP_PUSH_EMPTY_MAP) {
            if (sp < 64) stk[sp++] = make_ty(TY_MAP, 0, 0);
        } else if (op == MOP_PUSH_LAMBDA) {
            if (sp < 64) stk[sp++] = make_ty(TY_LAMBDA, TY_MUTEZ, TY_MUTEZ);
        } else if (op == MOP_DUP) {
            if (sp >= 1 && sp < 64) {
                stk[sp] = stk[sp - 1];
                sp++;
            }
        } else if (op == MOP_SWAP) {
            if (sp >= 2) {
                MichType t = stk[sp - 1];
                stk[sp - 1] = stk[sp - 2];
                stk[sp - 2] = t;
            }
        } else if (op == MOP_DROP) {
            if (sp >= 1) sp--;
        } else if (op == MOP_PAIR) {
            if (sp >= 2) {
                MichType car = stk[sp - 1];
                MichType cdr = stk[sp - 2];
                sp -= 2;
                stk[sp++] = make_ty(TY_PAIR, car.kind, cdr.kind);
            }
        } else if (op == MOP_UNPAIR) {
            if (sp >= 1 && stk[sp - 1].kind == TY_PAIR) {
                MichType p = stk[sp - 1];
                sp--;
                stk[sp++] = make_ty(p.cdr_kind ? p.cdr_kind : TY_MUTEZ, 0, 0);
                if (sp < 64) stk[sp++] = make_ty(p.car_kind ? p.car_kind : TY_MUTEZ, 0, 0);
            }
        } else if (op == MOP_CAR) {
            if (sp >= 1 && stk[sp - 1].kind == TY_PAIR) {
                uint8_t k = stk[sp - 1].car_kind;
                stk[sp - 1] = make_ty(k ? k : TY_MUTEZ, 0, 0);
            }
        } else if (op == MOP_CDR) {
            if (sp >= 1 && stk[sp - 1].kind == TY_PAIR) {
                uint8_t k = stk[sp - 1].cdr_kind;
                stk[sp - 1] = make_ty(k ? k : TY_MUTEZ, 0, 0);
            }
        } else if (op == MOP_ADD_MUTEZ || op == MOP_SUB_MUTEZ) {
            if (sp >= 2 && stk[sp - 1].kind == TY_MUTEZ && stk[sp - 2].kind == TY_MUTEZ) {
                sp--;
            }
        } else if (op == MOP_MUL_MUTEZ) {
            if (sp >= 2 && stk[sp - 1].kind == TY_MUTEZ && stk[sp - 2].kind == TY_INT) {
                sp -= 2;
                stk[sp++] = make_ty(TY_MUTEZ, 0, 0);
            }
        } else if (op == MOP_DIP) {
            if (sp >= 2) {
                MichType saved = stk[--sp];
                if (arg == MOP_DUP && sp >= 1 && sp < 64) { stk[sp] = stk[sp - 1]; sp++; }
                else if ((arg == MOP_ADD_MUTEZ || arg == MOP_SUB_MUTEZ) && sp >= 2) { sp--; }
                else if (arg == MOP_PAIR && sp >= 2) {
                    MichType a = stk[sp - 1], b = stk[sp - 2];
                    sp -= 2;
                    stk[sp++] = make_ty(TY_PAIR, a.kind, b.kind);
                }
                if (sp < 64) stk[sp++] = saved;
            }
        } else if (op == MOP_MAP_UPDATE) {
            if (sp >= 3 && stk[sp - 1].kind == TY_INT && stk[sp - 3].kind == TY_MAP) {
                sp -= 2;
            }
        } else if (op == MOP_MAP_GET) {
            if (sp >= 2 && stk[sp - 1].kind == TY_INT && stk[sp - 2].kind == TY_MAP) {
                sp -= 2;
                stk[sp++] = make_ty(TY_MUTEZ, 0, 0);
            }
        } else if (op == MOP_EXEC_LAMBDA) {
            if (sp >= 2 && stk[sp - 2].kind == TY_LAMBDA) {
                sp -= 2;
                stk[sp++] = make_ty(TY_MUTEZ, 0, 0);
            }
        }

        sig ^= (uint32_t)(op * 131 + sp * 17 + (sp > 0 ? stk[sp - 1].kind : 0));
        sig *= 16777619u;
    }

    return sig ^ (uint32_t)sp;
}
