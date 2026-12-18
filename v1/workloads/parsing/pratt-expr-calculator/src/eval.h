#ifndef EVAL_H
#define EVAL_H

#include "pratt.h"

typedef struct {
    int is_array;
    int64_t scalar;
    int64_t *elems;
    uint16_t len;
} DslValue;

typedef struct {
    uint32_t hash;
    DslValue val;
} EnvSlot;

typedef struct {
    EnvSlot *slots;
    uint32_t count;
    uint32_t cap;
    uint32_t eval_errors;
} EvalEnv;

EvalEnv *eval_env_create(void);
DslValue eval_ast(EvalEnv *env, const AstNode *n);
uint32_t hash_ident_cstr(const char *s);

#endif
