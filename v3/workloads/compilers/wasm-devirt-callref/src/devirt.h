#ifndef DEVIRT_H
#define DEVIRT_H

#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    IR_REF_FUNC = 1,
    IR_COPY = 2,
    IR_PHI = 3,
    IR_TABLE_SET = 4,
    IR_TABLE_GET = 5,
    IR_CALL_REF = 6,
    IR_RETURN_CALL_REF = 7,
    IR_DIRECT_CALL = 8,
    IR_RETURN_CALL = 9,
} IrOp;

typedef struct {
    IrOp op;
    uint16_t sig_id;
    uint16_t dst_node;
    uint16_t src0;
    uint16_t src1;
    int32_t target_fn; /* resolved fn_id when devirtualized */
} IrInsn;

typedef struct {
    uint16_t fn_id;
    uint16_t sig_id;
    uint32_t insn_start;
    uint32_t insn_count;
} WasmFunc;

typedef struct {
    uint32_t kind; /* 0 = devirt direct, 1 = call_ref */
    uint32_t arg;
} DispatchSite;

#define MAX_FUNCS 32
#define MAX_SIGS 8
#define MAX_NODES 256
#define MAX_INSNS 512

typedef struct {
    WasmFunc funcs[MAX_FUNCS];
    uint32_t n_funcs;
    IrInsn insns[MAX_INSNS];
    uint32_t n_insns;
    uint32_t flow_mask[MAX_NODES];
    uint32_t sig_table_mask[MAX_SIGS];
    uint32_t devirt_count;
    uint32_t poly_count;
} DevirtProgram;

void build_devirt_program(DevirtProgram* prog, uint64_t seed);
uint32_t run_devirt_pass(DevirtProgram* prog, DispatchSite* sites, uint32_t max_sites);

__attribute__((import_module("callref_rt"), import_name("exec_devirt_sites")))
uint32_t rt_exec_devirt_sites(uint32_t ptr, uint32_t count);

#ifdef __cplusplus
}
#endif

#endif
