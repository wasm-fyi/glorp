#include "michelson.h"
#include "blake3.h"

static void emit(MichProgram *p, int32_t op, int32_t arg, int64_t imm) {
    if (p->len < 96) {
        p->insns[p->len].op = op;
        p->insns[p->len].arg = arg;
        p->insns[p->len].imm = imm;
        p->len++;
    }
}

void mich_build_contract(int32_t id, uint32_t seed, MichProgram *out) {
    out->len = 0;
    int64_t s = (int64_t)(seed & 0xffffu) + 1000;

    if (id == 0) {
        /* Contract 0: Multisig & Vesting PAIR/UNPAIR/DIP/ADD_MUTEZ + overflow trap test */
        emit(out, MOP_PUSH_MUTEZ, 0, s * 100);
        emit(out, MOP_PUSH_MUTEZ, 0, s * 250);
        emit(out, MOP_PAIR, 0, 0);
        emit(out, MOP_UNPAIR, 0, 0);
        emit(out, MOP_DUP, 0, 0);
        emit(out, MOP_DIP, MOP_ADD_MUTEZ, 0);
        emit(out, MOP_ADD_MUTEZ, 0, 0);
        emit(out, MOP_PUSH_MUTEZ, 0, 500);
        emit(out, MOP_SWAP, 0, 0);
        emit(out, MOP_SUB_MUTEZ, 0, 0);
        /* Trigger deliberate mutez overflow exception & verify clean catch */
        emit(out, MOP_DUP, 0, 0);
        emit(out, MOP_PUSH_MUTEZ, 0, 0x7ffffffffffffff0LL);
        emit(out, MOP_ADD_MUTEZ, 0, 0);
        emit(out, MOP_DROP, 0, 0);
    } else if (id == 1) {
        /* Contract 1: AMM swap fee + underflow exception test + PAIR reserve packing */
        emit(out, MOP_PUSH_INT, 0, 3);
        emit(out, MOP_PUSH_MUTEZ, 0, s * 500);
        emit(out, MOP_MUL_MUTEZ, 0, 0);
        emit(out, MOP_PUSH_MUTEZ, 0, s * 400);
        emit(out, MOP_SWAP, 0, 0);
        emit(out, MOP_SUB_MUTEZ, 0, 0);
        emit(out, MOP_PUSH_MUTEZ, 0, s * 120);
        emit(out, MOP_PAIR, 0, 0);
        emit(out, MOP_DUP, 0, 0);
        emit(out, MOP_CAR, 0, 0);
        emit(out, MOP_DIP, MOP_CDR, 0);
        emit(out, MOP_ADD_MUTEZ, 0, 0);
        /* Deliberate underflow: 10 - 99999999 */
        emit(out, MOP_PUSH_MUTEZ, 0, 99999999LL);
        emit(out, MOP_PUSH_MUTEZ, 0, 10LL);
        emit(out, MOP_SUB_MUTEZ, 0, 0);
        emit(out, MOP_DROP, 0, 0);
        emit(out, MOP_DROP, 0, 0);
    } else if (id == 2) {
        /* Contract 2: Lambda fee/bonus callbacks via call_ref + DIP */
        emit(out, MOP_PUSH_LAMBDA, 0, 45); /* fee 45 bps */
        emit(out, MOP_PUSH_MUTEZ, 0, s * 1000);
        emit(out, MOP_EXEC_LAMBDA, 0, 0);
        emit(out, MOP_PUSH_LAMBDA, 1, 5);  /* bonus x5 */
        emit(out, MOP_SWAP, 0, 0);
        emit(out, MOP_EXEC_LAMBDA, 0, 0);
        emit(out, MOP_PUSH_LAMBDA, 2, 0);  /* clamp <= 5M */
        emit(out, MOP_SWAP, 0, 0);
        emit(out, MOP_EXEC_LAMBDA, 0, 0);
        emit(out, MOP_PUSH_MUTEZ, 0, 12345);
        emit(out, MOP_PAIR, 0, 0);
        emit(out, MOP_UNPAIR, 0, 0);
        emit(out, MOP_ADD_MUTEZ, 0, 0);
    } else {
        /* Contract 3: Batch ledger Map updates & lookups */
        emit(out, MOP_PUSH_EMPTY_MAP, 0, 0);
        for (int32_t k = 1; k <= 8; k++) {
            emit(out, MOP_PUSH_MUTEZ, 0, (s + k * 73) * 100);
            emit(out, MOP_PUSH_INT, 0, (int64_t)(k * 3 + (int32_t)(seed & 3u)));
            emit(out, MOP_MAP_UPDATE, 0, 0);
        }
        emit(out, MOP_DUP, 0, 0);
        emit(out, MOP_PUSH_INT, 0, (int64_t)(3 * 3 + (int32_t)(seed & 3u)));
        emit(out, MOP_MAP_GET, 0, 0);
        emit(out, MOP_DIP, MOP_DUP, 0);
        emit(out, MOP_SWAP, 0, 0);
        emit(out, MOP_PUSH_INT, 0, (int64_t)(6 * 3 + (int32_t)(seed & 3u)));
        emit(out, MOP_MAP_GET, 0, 0);
        emit(out, MOP_ADD_MUTEZ, 0, 0);
        emit(out, MOP_PAIR, 0, 0);
    }
}

uint64_t mich_run_contract(int32_t id, uint32_t seed) {
    MichProgram prog;
    mich_build_contract(id, seed, &prog);
    uint32_t tc_sig = mich_typecheck(&prog);

    mich_gc_reset();
    int32_t err_mask = 0;

    for (int32_t i = 0; i < prog.len; i++) {
        const MichInsn *in = &prog.insns[i];
        if (in->op == MOP_PUSH_INT) {
            mich_push_int(in->imm);
        } else if (in->op == MOP_PUSH_MUTEZ) {
            mich_push_mutez(in->imm);
        } else if (in->op == MOP_PUSH_EMPTY_MAP) {
            mich_push_empty_map();
        } else if (in->op == MOP_PUSH_LAMBDA) {
            mich_push_lambda(in->arg, in->imm);
        } else {
            int32_t rc = mich_exec_op(in->op, in->arg);
            if (rc != 0) {
                err_mask = (err_mask << 4) ^ (-rc);
            }
        }
    }

    int64_t top_digest = mich_peek_digest();
    int64_t gc_trace = mich_get_stat(4);
    int64_t call_refs = mich_get_stat(1);
    int64_t exns = mich_get_stat(2);

    /* Hash contract state commitment with vendored BLAKE3 */
    uint8_t msg[32];
    uint64_t words[4];
    words[0] = (uint64_t)top_digest;
    words[1] = (uint64_t)gc_trace;
    words[2] = ((uint64_t)tc_sig << 32) | (uint32_t)err_mask;
    words[3] = ((uint64_t)call_refs << 32) | (uint32_t)exns;
    for (int i = 0; i < 4; i++) {
        for (int b = 0; b < 8; b++) {
            msg[i * 8 + b] = (uint8_t)(words[i] >> (b * 8));
        }
    }

    blake3_hasher hasher;
    uint8_t out_hash[BLAKE3_OUT_LEN];
    blake3_hasher_init(&hasher);
    blake3_hasher_update(&hasher, msg, sizeof(msg));
    blake3_hasher_finalize(&hasher, out_hash, BLAKE3_OUT_LEN);

    uint64_t res = 0;
    for (int b = 0; b < 8; b++) {
        res |= ((uint64_t)out_hash[b]) << (b * 8);
    }
    return res;
}
