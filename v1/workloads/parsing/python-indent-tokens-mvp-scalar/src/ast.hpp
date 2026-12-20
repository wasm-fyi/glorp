#pragma once

#include "tokens.hpp"
#include <stddef.h>
#include <stdint.h>

extern "C" {
#include "glorp_shim.h"
}

namespace py312 {

enum class NodeKind : uint8_t {
    MODULE = 0,
    FUNC_DEF,
    CLASS_DEF,
    IF_STMT,
    FOR_STMT,
    WHILE_STMT,
    MATCH_STMT,
    CASE_ARM,
    RETURN_STMT,
    ASSIGN_STMT,
    EXPR_STMT,
    BLOCK,

    // Expressions
    NAME_EXPR,
    NUMBER_EXPR,
    STRING_EXPR,
    FSTRING_EXPR,
    UNARY_EXPR,
    BINARY_EXPR,
    TERNARY_EXPR,
    CALL_EXPR,
    ATTR_EXPR,
    SUBSCRIPT_EXPR,
    LIST_EXPR,
    TUPLE_EXPR,
    DICT_EXPR,
    LAMBDA_EXPR,
    WALRUS_EXPR,
};

struct AstNode {
    NodeKind kind = NodeKind::NAME_EXPR;
    TokKind op = TokKind::EOF_TOK;
    StrRef text{};
    double num_val = 0.0;
    bool is_float = false;
    AstNode *left = nullptr;
    AstNode *right = nullptr;
    AstNode *extra = nullptr;
    AstNode **items = nullptr;
    uint32_t item_count = 0;
};

struct AstArena {
    AstNode *alloc_node() {
        return static_cast<AstNode *>(glorp_calloc(1, sizeof(AstNode)));
    }
    AstNode **alloc_ptrs(uint32_t n) {
        if (n == 0) return nullptr;
        return static_cast<AstNode **>(glorp_calloc(n, sizeof(AstNode *)));
    }
};

} // namespace py312
