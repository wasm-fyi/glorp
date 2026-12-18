#ifndef WASM_VM_H
#define WASM_VM_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include "glorp_shim.h"

#define WASM_PAGE_SIZE 65536u
#define WASM_MAX_TYPES 32
#define WASM_MAX_FUNCS 64
#define WASM_MAX_PARAMS 16
#define WASM_MAX_LOCALS 64
#define WASM_MAX_GLOBALS 32
#define WASM_MAX_EXPORTS 32
#define WASM_MAX_TABLE 64
#define WASM_MAX_JUMPS 512

#define VM_VAL_STACK 1024
#define VM_LBL_STACK 256
#define VM_CALL_STACK 128
#define VM_LOCAL_STACK 2048

typedef enum {
    VAL_I32 = 0x7F,
    VAL_I64 = 0x7E,
    VAL_F32 = 0x7D,
    VAL_F64 = 0x7C,
    VAL_EMPTY = 0x40
} WasmValType;

typedef struct {
    WasmValType type;
    union {
        int32_t i32;
        int64_t i64;
        uint32_t u32;
        uint64_t u64;
    } u;
} WasmVal;

typedef struct {
    uint8_t params[WASM_MAX_PARAMS];
    uint32_t nparams;
    uint8_t results[4];
    uint32_t nresults;
} FuncType;

typedef enum {
    BLK_FUNC = 0,
    BLK_BLOCK = 1,
    BLK_LOOP = 2,
    BLK_IF = 3
} BlockKind;

typedef struct {
    uint32_t op_pc;
    uint32_t else_pc;
    uint32_t end_pc;
    uint8_t arity;
    uint8_t kind;
    uint8_t result_type;
} JumpEntry;

typedef struct {
    uint32_t type_idx;
    uint8_t local_types[WASM_MAX_LOCALS];
    uint32_t nlocals; // excluding params
    const uint8_t *code;
    uint32_t code_len;
    JumpEntry *jumps;
    uint32_t njumps;
} WasmFunc;

typedef struct {
    uint8_t type;
    bool is_mut;
    WasmVal val;
} WasmGlobal;

typedef struct {
    int32_t elems[WASM_MAX_TABLE];
    uint32_t size;
    uint32_t max_size;
    bool present;
} WasmTable;

typedef struct {
    uint8_t *data;
    uint32_t pages;
    uint32_t max_pages;
    uint32_t byte_len;
    bool present;
} WasmMemory;

typedef struct {
    char name[32];
    uint8_t kind; // 0=func, 1=table, 2=mem, 3=global
    uint32_t idx;
} WasmExport;

typedef struct {
    FuncType types[WASM_MAX_TYPES];
    uint32_t ntypes;

    WasmFunc funcs[WASM_MAX_FUNCS];
    uint32_t nfuncs;

    WasmGlobal globals[WASM_MAX_GLOBALS];
    uint32_t nglobals;

    WasmTable table;
    WasmMemory mem;

    WasmExport exports[WASM_MAX_EXPORTS];
    uint32_t nexports;

    int32_t start_func;
    uint64_t section_hash;
} WasmModule;

typedef struct {
    uint8_t kind;
    uint8_t arity;
    uint32_t val_height;
    uint32_t cont_pc;
    uint32_t end_pc;
} ControlLabel;

typedef struct {
    uint32_t func_idx;
    uint32_t pc;
    uint32_t locals_base;
    uint32_t lbl_base;
    uint32_t val_base;
    uint8_t ret_arity;
} CallFrame;

typedef enum {
    TRAP_NONE = 0,
    TRAP_UNREACHABLE = 1,
    TRAP_OOB_MEMORY = 2,
    TRAP_DIV_ZERO = 3,
    TRAP_INT_OVERFLOW = 4,
    TRAP_INDIRECT_UNINIT = 5,
    TRAP_INDIRECT_TYPE = 6,
    TRAP_INDIRECT_OOB = 7,
    TRAP_CALL_DEPTH = 8,
    TRAP_STACK_OVERFLOW = 9,
    TRAP_DECODE_ERROR = 10,
    TRAP_STEP_LIMIT = 11
} TrapCode;

typedef struct {
    WasmModule *mod;
    WasmVal vals[VM_VAL_STACK];
    uint32_t vsp;

    ControlLabel lbls[VM_LBL_STACK];
    uint32_t lsp;

    CallFrame frames[VM_CALL_STACK];
    uint32_t csp;

    WasmVal locals[VM_LOCAL_STACK];
    uint32_t loc_sp;

    TrapCode trap;
    uint64_t steps;
    uint64_t call_count;
    uint64_t mem_ops;
} WasmVM;

bool wasm_decode_module(WasmModule *mod, const uint8_t *buf, uint32_t len);
void wasm_vm_init(WasmVM *vm, WasmModule *mod);
bool wasm_vm_invoke(WasmVM *vm, const char *export_name, const WasmVal *args, uint32_t nargs, WasmVal *out_ret, uint64_t max_steps);

#endif
