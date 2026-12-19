#ifndef SBF_ISA_H
#define SBF_ISA_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

/* eBPF / Solana SBF 64-bit instruction encoding (8 bytes per slot) */
typedef struct {
    uint8_t opcode;
    uint8_t regs;   /* low 4 bits = dst, high 4 bits = src */
    int16_t off;
    int32_t imm;
} SbfInsn;

static inline uint8_t sbf_dst(SbfInsn insn) { return (uint8_t)(insn.regs & 0x0Fu); }
static inline uint8_t sbf_src(SbfInsn insn) { return (uint8_t)((insn.regs >> 4) & 0x0Fu); }
static inline uint8_t sbf_regs(uint8_t dst, uint8_t src) {
    return (uint8_t)((dst & 0x0Fu) | ((src & 0x0Fu) << 4));
}

/* Instruction classes (low 3 bits of opcode) */
#define BPF_LD     0x00u
#define BPF_LDX    0x01u
#define BPF_ST     0x02u
#define BPF_STX    0x03u
#define BPF_ALU    0x04u
#define BPF_JMP    0x05u
#define BPF_JMP32  0x06u
#define BPF_ALU64  0x07u

/* Source operand modifier (bit 3) */
#define BPF_K      0x00u /* 32-bit immediate */
#define BPF_X      0x08u /* source register */

/* Size modifiers for LD/LDX/ST/STX (bits 3..4) */
#define BPF_W      0x00u /* 32-bit */
#define BPF_H      0x08u /* 16-bit */
#define BPF_B      0x10u /* 8-bit */
#define BPF_DW     0x18u /* 64-bit */

/* Mode modifiers for LD/LDX/ST/STX (bits 5..7) */
#define BPF_IMM    0x00u
#define BPF_MEM    0x60u

/* ALU / ALU64 operation codes (high 4 bits) */
#define BPF_ADD    0x00u
#define BPF_SUB    0x10u
#define BPF_MUL    0x20u
#define BPF_DIV    0x30u
#define BPF_OR     0x40u
#define BPF_AND    0x50u
#define BPF_LSH    0x60u
#define BPF_RSH    0x70u
#define BPF_NEG    0x80u
#define BPF_MOD    0x90u
#define BPF_XOR    0xA0u
#define BPF_MOV    0xB0u
#define BPF_ARSH   0xC0u
#define BPF_END    0xD0u /* Endianness conversion (ALU only): K=LE, X=BE */
#define BPF_SDIV   0xE0u /* SBF v2 signed division */

/* JMP / JMP32 operation codes (high 4 bits) */
#define BPF_JA     0x00u
#define BPF_JEQ    0x10u
#define BPF_JGT    0x20u
#define BPF_JGE    0x30u
#define BPF_JSET   0x40u
#define BPF_JNE    0x50u
#define BPF_JSGT   0x60u
#define BPF_JSGE   0x70u
#define BPF_CALL   0x80u
#define BPF_EXIT   0x90u
#define BPF_JLT    0xA0u
#define BPF_JLE    0xB0u
#define BPF_JSLT   0xC0u
#define BPF_JSLE   0xD0u

/* Convenience composed opcodes */
#define OP_LDDW     (BPF_LD  | BPF_DW | BPF_IMM)
#define OP_LDXB     (BPF_LDX | BPF_B  | BPF_MEM)
#define OP_LDXH     (BPF_LDX | BPF_H  | BPF_MEM)
#define OP_LDXW     (BPF_LDX | BPF_W  | BPF_MEM)
#define OP_LDXDW    (BPF_LDX | BPF_DW | BPF_MEM)
#define OP_STB      (BPF_ST  | BPF_B  | BPF_MEM)
#define OP_STH      (BPF_ST  | BPF_H  | BPF_MEM)
#define OP_STW      (BPF_ST  | BPF_W  | BPF_MEM)
#define OP_STDW     (BPF_ST  | BPF_DW | BPF_MEM)
#define OP_STXB     (BPF_STX | BPF_B  | BPF_MEM)
#define OP_STXH     (BPF_STX | BPF_H  | BPF_MEM)
#define OP_STXW     (BPF_STX | BPF_W  | BPF_MEM)
#define OP_STXDW    (BPF_STX | BPF_DW | BPF_MEM)

#define OP_CALL_SYS   (BPF_JMP | BPF_CALL | BPF_K) /* src=0 => syscall id in imm, src=1 => PC-relative local call */
#define OP_EXIT       (BPF_JMP | BPF_EXIT)
#define OP_JA         (BPF_JMP | BPF_JA)

/* SBF Virtual Address Space Regions */
#define SBF_MM_RODATA_START 0x100000000ULL
#define SBF_MM_STACK_START  0x200000000ULL
#define SBF_MM_HEAP_START   0x300000000ULL
#define SBF_MM_INPUT_START  0x400000000ULL

#define SBF_STACK_FRAME_SIZE 4096u
#define SBF_STACK_GAP_SIZE   4096u
#define SBF_MAX_CALL_DEPTH   16u
#define SBF_RODATA_SIZE      4096u
#define SBF_HEAP_SIZE        32768u
#define SBF_INPUT_SIZE       16384u

/* SBF Syscall IDs (Solana-style 32-bit hash identifiers) */
#define SYS_BLAKE3         0x17E40350
#define SYS_XXHASH64       0x2A91F311
#define SYS_MEMCPY         0x717CC4A3
#define SYS_MEMSET         0x3770FB22
#define SYS_MEMCMP         0x5FDCDE31
#define SYS_ORACLE_TWAP    0x4B881D01
#define SYS_AMM_SWAP_QUOTE 0x4B881D02
#define SYS_LOG_METRIC     0x6B3A9012

/* VM Execution & Verifier Error Codes */
typedef enum {
    SBF_OK = 0,
    SBF_ERR_VERIFY_EMPTY = 1,
    SBF_ERR_VERIFY_OPCODE = 2,
    SBF_ERR_VERIFY_REG = 3,
    SBF_ERR_VERIFY_R10_WRITE = 4,
    SBF_ERR_VERIFY_JUMP_TARGET = 5,
    SBF_ERR_VERIFY_LDDW_SPLIT = 6,
    SBF_ERR_VERIFY_DIV_ZERO_IMM = 7,
    SBF_ERR_VERIFY_SHIFT_OOB = 8,
    SBF_ERR_VERIFY_NO_EXIT = 9,
    SBF_ERR_VERIFY_UNINIT_REG = 10,
    SBF_ERR_VERIFY_SYSCALL = 11,
    SBF_ERR_CU_EXCEEDED = 20,
    SBF_ERR_ACCESS_VIOLATION = 21,
    SBF_ERR_DIV_BY_ZERO = 22,
    SBF_ERR_CALL_DEPTH = 23,
    SBF_ERR_INVALID_PC = 24,
    SBF_ERR_SYSCALL_FAIL = 25
} SbfError;

#endif /* SBF_ISA_H */
