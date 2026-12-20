#ifndef PIKEVM_H
#define PIKEVM_H

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

#define MAX_CAPS 10
#define NUM_SLOTS (MAX_CAPS * 2)

typedef enum {
    OP_CHAR = 0,
    OP_ANY,
    OP_CLASS,
    OP_BOL,
    OP_EOL,
    OP_SPLIT,
    OP_JMP,
    OP_SAVE,
    OP_MATCH
} Opcode;

typedef struct {
    uint8_t  op;
    uint8_t  ch;
    uint16_t slot;
    uint32_t x;
    uint32_t y;
    uint32_t cclass[8]; /* 256-bit bitmap for OP_CLASS */
} Inst;

typedef struct {
    Inst    *insts;
    uint32_t len;
    uint32_t cap;
    uint32_t num_groups;
} RegexProg;

RegexProg *regex_compile(const char *pattern);
void regex_free(RegexProg *prog);

/* Returns 1 if matched, 0 otherwise. Fills caps[0..NUM_SLOTS-1] (-1 if unset). */
int pikevm_exec(const RegexProg *prog, const char *input, size_t input_len,
                size_t start_pos, int anchored, int32_t *caps, uint64_t *steps_out);

#endif
