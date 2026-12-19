#include "parrot.hpp"

static void emit(PirProgram &p, PirOp op, int32_t a = 0, int32_t b = 0, int32_t c = 0, double dval = 0.0) {
    if (p.len < 128) {
        p.insns[p.len++] = PirInsn{op, a, b, c, dval};
    }
}

void build_pir_program(int32_t prog_id, uint32_t seed, PirProgram &out) {
    out.len = 0;
    int32_t s = static_cast<int32_t>(seed & 0x3fffu) + 7;

    if (prog_id == 0) {
        // Program 0: Polymorphic numeric promotion loop (IntegerPMC + FloatPMC + StringPMC)
        emit(out, PIR_NEW_INT, 0, s, 0);
        emit(out, PIR_NEW_FLOAT, 1, 0, 0, 1.5);
        emit(out, PIR_NEW_STR, 2, s * 131, 6);
        emit(out, PIR_SET_I_IC, 0, 0); // I0 = 0
        emit(out, PIR_SET_I_IC, 1, 16); // I1 = 16
        int32_t lp = out.len;
        int32_t brExit = out.len;
        emit(out, PIR_LT_I_BRANCH, 0, 1, 0); // if !(I0 < I1) jump to end
        emit(out, PIR_ADD_P, 3, 0, 1); // P3 = Int + Float -> FloatPMC
        emit(out, PIR_MUL_P, 4, 3, 2); // P4 = Float * String -> FloatPMC
        emit(out, PIR_ADD_P, 0, 0, 2); // P0 = Int + String -> IntPMC
        emit(out, PIR_ADD_P, 2, 2, 0); // P2 = String + Int -> StringPMC
        emit(out, PIR_ADD_I, 0, 0, 1); // I0 += 1 (b=1 imm? let's use I2=1)
        emit(out, PIR_BRANCH, lp);
        out.insns[brExit].c = out.len;
        emit(out, PIR_ADD_P, 5, 4, 0);
        emit(out, PIR_GET_INT, 2, 5); // I2 = int(P5)
        emit(out, PIR_HALT, 2);
    } else if (prog_id == 1) {
        // Program 1: ResizablePMCArray dynamic vector + keyed polymorphic vtable dispatch
        emit(out, PIR_NEW_ARRAY, 0);
        emit(out, PIR_SET_I_IC, 0, 0);
        emit(out, PIR_SET_I_IC, 1, 20);
        int32_t lp = out.len;
        int32_t brEnd = out.len;
        emit(out, PIR_LT_I_BRANCH, 0, 1, 0);
        emit(out, PIR_NEW_INT, 1, s, 0);
        emit(out, PIR_NEW_FLOAT, 2, 0, 0, 0.25);
        emit(out, PIR_MUL_P, 3, 1, 2);
        emit(out, PIR_ADD_P, 0, 0, 3); // array.add(P3) appends!
        emit(out, PIR_ADD_I, 0, 0, 1);
        emit(out, PIR_BRANCH, lp);
        out.insns[brEnd].c = out.len;

        emit(out, PIR_NEW_INT, 4, 0);
        emit(out, PIR_SET_I_IC, 0, 0);
        int32_t lp2 = out.len;
        int32_t brEnd2 = out.len;
        emit(out, PIR_LT_I_BRANCH, 0, 1, 0);
        emit(out, PIR_GET_KEYED, 5, 0, -1); // key from I0
        emit(out, PIR_ADD_P, 4, 4, 5);
        emit(out, PIR_ADD_I, 0, 0, 1);
        emit(out, PIR_BRANCH, lp2);
        out.insns[brEnd2].c = out.len;

        emit(out, PIR_ELEMENTS, 3, 0);
        emit(out, PIR_GET_INT, 2, 4);
        emit(out, PIR_HALT, 2);
    } else if (prog_id == 2) {
        // Program 2: HashPMC symbol table + polymorphic keyed lookup/update
        emit(out, PIR_NEW_HASH, 0);
        emit(out, PIR_SET_I_IC, 0, 0);
        emit(out, PIR_SET_I_IC, 1, 16);
        int32_t lp = out.len;
        int32_t brEnd = out.len;
        emit(out, PIR_LT_I_BRANCH, 0, 1, 0);
        emit(out, PIR_NEW_STR, 1, s * 17, 4);
        emit(out, PIR_NEW_INT, 2, s * 3, 0);
        emit(out, PIR_ADD_P, 3, 1, 2);
        emit(out, PIR_SET_KEYED, 0, -1, 3); // key from I0 * 7
        emit(out, PIR_ADD_I, 0, 0, 1);
        emit(out, PIR_BRANCH, lp);
        out.insns[brEnd].c = out.len;

        emit(out, PIR_NEW_INT, 4, 1);
        emit(out, PIR_SET_I_IC, 0, 0);
        int32_t lp2 = out.len;
        int32_t brEnd2 = out.len;
        emit(out, PIR_LT_I_BRANCH, 0, 1, 0);
        emit(out, PIR_GET_KEYED, 5, 0, -1);
        emit(out, PIR_ADD_P, 4, 4, 5);
        emit(out, PIR_ADD_I, 0, 0, 1);
        emit(out, PIR_BRANCH, lp2);
        out.insns[brEnd2].c = out.len;

        emit(out, PIR_ELEMENTS, 3, 0);
        emit(out, PIR_GET_INT, 2, 4);
        emit(out, PIR_HALT, 2);
    } else {
        // Program 3: Nested register-frame subroutine calls + polymorphic dot-product
        int32_t brMain = out.len;
        emit(out, PIR_BRANCH, 0);

        // sub_dot(P0, P1) -> P0 = P0 * P1 + P0
        int32_t subPc = out.len;
        emit(out, PIR_MUL_P, 2, 0, 1);
        emit(out, PIR_ADD_P, 0, 2, 0);
        emit(out, PIR_RET, 0);

        out.insns[brMain].a = out.len;
        emit(out, PIR_NEW_INT, 0, s, 0);
        emit(out, PIR_NEW_FLOAT, 1, 0, 0, 2.25);
        emit(out, PIR_SET_I_IC, 0, 0);
        emit(out, PIR_SET_I_IC, 1, 10);
        int32_t lp = out.len;
        int32_t brDone = out.len;
        emit(out, PIR_LT_I_BRANCH, 0, 1, 0);
        emit(out, PIR_CALL_SUB, subPc, 2);
        emit(out, PIR_ADD_I, 0, 0, 1);
        emit(out, PIR_BRANCH, lp);
        out.insns[brDone].c = out.len;
        emit(out, PIR_GET_INT, 2, 0);
        emit(out, PIR_HALT, 2);
    }
}
