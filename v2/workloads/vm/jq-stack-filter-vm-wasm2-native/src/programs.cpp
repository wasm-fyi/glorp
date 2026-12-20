#include "programs.hpp"
#include "glorp_shim.h"
#include <string.h>

namespace jqvm {

static const char* ORDERS_JSON = R"JSON({
  "store": "wasm-mart",
  "orders": [
    {
      "id": 101, "status": "paid", "region": "us",
      "items": [
        {"sku": "A1", "qty": 3, "price": 20},
        {"sku": "B2", "qty": 1, "price": 15},
        {"sku": "C3", "qty": 5, "price": 12}
      ]
    },
    {
      "id": 102, "status": "pending", "region": "eu",
      "items": [
        {"sku": "D4", "qty": 10, "price": 9}
      ]
    },
    {
      "id": 103, "status": "paid", "region": "jp",
      "items": [
        {"sku": "E5", "qty": 2, "price": 35},
        {"sku": "F6", "qty": 4, "price": 10},
        {"sku": "G7", "qty": 6, "price": 11}
      ]
    },
    {
      "id": 104, "status": "paid", "region": "us",
      "items": [
        {"sku": "H8", "qty": 1, "price": 95},
        {"sku": "J9", "qty": 2, "price": 8}
      ]
    }
  ]
})JSON";

uint64_t run_orders_pipeline(JqVM& vm) {
    Jv doc = parse_json_str(ORDERS_JSON, strlen(ORDERS_JSON));
    if (doc.kind != JV_OBJ) return 0ULL;

    vm.reset();
    int32_t k_orders = vm.add_const(jv_str_c("orders"));
    int32_t k_status = vm.add_const(jv_str_c("status"));
    int32_t k_paid   = vm.add_const(jv_str_c("paid"));
    int32_t k_items  = vm.add_const(jv_str_c("items"));
    int32_t k_qty    = vm.add_const(jv_str_c("qty"));
    int32_t k_price  = vm.add_const(jv_str_c("price"));
    int32_t k_sku    = vm.add_const(jv_str_c("sku"));
    int32_t k_total  = vm.add_const(jv_str_c("total"));
    int32_t k_40     = vm.add_const(jv_int(40));
    int32_t k_0      = vm.add_const(jv_int(0));

    // Program 1: [ .orders[] | select(.status == "paid") | .items[] | select((.qty * .price) > 40) | {sku: .sku, total: (.qty * .price)} ]
    uint32_t p1_start = vm.code_len;
    uint32_t b1 = vm.emit(OP_SUBEXP_BEGIN, 0);
    vm.emit(OP_INDEX_K, k_orders);
    vm.emit(OP_EACH, 0);
    // select(.status == "paid")
    vm.emit(OP_DUP);
    vm.emit(OP_INDEX_K, k_status);
    vm.emit(OP_LOADK, k_paid);
    vm.emit(OP_EQ);
    vm.emit(OP_SELECT);
    // .items[]
    vm.emit(OP_INDEX_K, k_items);
    vm.emit(OP_EACH, 0);
    // compute total = .qty * .price -> var 0
    vm.emit(OP_DUP);
    vm.emit(OP_INDEX_K, k_qty);
    vm.emit(OP_DUP2);
    vm.emit(OP_INDEX_K, k_price);
    vm.emit(OP_MUL);
    vm.emit(OP_DUP);
    vm.emit(OP_VAR_STORE, 0); // var0 = qty * price
    vm.emit(OP_LOADK, k_40);
    vm.emit(OP_GT);
    vm.emit(OP_SELECT);
    // build {sku: .sku, total: var0}
    vm.emit(OP_VAR_STORE, 1); // var1 = item
    vm.emit(OP_OBJ_NEW);
    vm.emit(OP_VAR_LOAD, 1);
    vm.emit(OP_INDEX_K, k_sku);
    vm.emit(OP_OBJ_SET_K, k_sku);
    vm.emit(OP_VAR_LOAD, 0);
    vm.emit(OP_OBJ_SET_K, k_total);
    vm.emit(OP_SUBEXP_APPEND);
    uint32_t e1 = vm.emit(OP_SUBEXP_END);
    vm.patch_arg(b1, static_cast<int32_t>(e1));
    vm.emit(OP_YIELD);

    if (!vm.run(p1_start, doc) || vm.out_len != 1u) return 0ULL;
    // Expected 5 qualifying items: A1(60), C3(60), E5(70), G7(66), H8(95)
    if (vm.outputs[0].kind != JV_ARR || vm.outputs[0].arr->len != 5u) return 0ULL;

    uint64_t h = vm.hash_outputs(0x9E3779B97F4A7C15ULL);

    // Program 2: reduce (.orders[] | .items[] | .qty) as $q (0; . + $q)
    uint32_t p2_start = vm.code_len;
    vm.emit(OP_LOADK, k_0);
    vm.emit(OP_ACC_STORE, 0); // acc = 0
    uint32_t r_fork = vm.emit(OP_FORK, 0);
    vm.emit(OP_INDEX_K, k_orders);
    vm.emit(OP_EACH, 0);
    vm.emit(OP_INDEX_K, k_items);
    vm.emit(OP_EACH, 0);
    vm.emit(OP_INDEX_K, k_qty);
    vm.emit(OP_ACC_LOAD, 0);
    vm.emit(OP_ADD);
    vm.emit(OP_ACC_STORE, 0);
    vm.emit(OP_BACKTRACK);
    uint32_t r_done = vm.emit(OP_POP); // pop original input
    vm.patch_arg(r_fork, static_cast<int32_t>(r_done));
    vm.emit(OP_ACC_LOAD, 0);
    vm.emit(OP_YIELD);

    if (!vm.run(p2_start, doc) || vm.out_len != 1u) return 0ULL;
    // Total qty across all orders: (3+1+5) + 10 + (2+4+6) + (1+2) = 9+10+12+3 = 34
    if (vm.outputs[0].kind != JV_INT || vm.outputs[0].i != 34) return 0ULL;

    return vm.hash_outputs(h);
}

static const char* MATRIX_JSON = R"JSON({
  "matrix": [
    [4, 15, 22, 9],
    [8, 12, 30, 1],
    [19, 3, 25, 14],
    [11, 42, 7, 18]
  ],
  "fallback": null
})JSON";

uint64_t run_matrix_backtrack_pipeline(JqVM& vm) {
    Jv doc = parse_json_str(MATRIX_JSON, strlen(MATRIX_JSON));
    if (doc.kind != JV_OBJ) return 0ULL;

    vm.reset();
    int32_t k_matrix   = vm.add_const(jv_str_c("matrix"));
    int32_t k_fallback = vm.add_const(jv_str_c("fallback"));
    int32_t k_0        = vm.add_const(jv_int(0));
    int32_t k_4        = vm.add_const(jv_int(4));
    int32_t k_10       = vm.add_const(jv_int(10));
    int32_t k_99       = vm.add_const(jv_int(99));

    // [ (range(0; 4) as $r | .matrix[$r][] | select(. > 10)), (.fallback // 99) ]
    uint32_t p_start = vm.code_len;
    uint32_t b = vm.emit(OP_SUBEXP_BEGIN, 0);
    uint32_t f_union = vm.emit(OP_FORK, 0);

    // Branch 1: . as $doc | range(0; 4) as $r | $doc.matrix[$r][] | select(. > 10)
    vm.emit(OP_VAR_STORE, 1); // $doc
    vm.emit(OP_LOADK, k_0);
    vm.emit(OP_LOADK, k_4);
    vm.emit(OP_RANGE);
    vm.emit(OP_VAR_STORE, 0); // $r
    vm.emit(OP_VAR_LOAD, 1);
    vm.emit(OP_INDEX_K, k_matrix);
    vm.emit(OP_VAR_LOAD, 0);
    vm.emit(OP_INDEX, 0);
    vm.emit(OP_EACH, 0);
    vm.emit(OP_DUP);
    vm.emit(OP_LOADK, k_10);
    vm.emit(OP_GT);
    vm.emit(OP_SELECT);
    vm.emit(OP_SUBEXP_APPEND);

    // Branch 2: .fallback // 99
    uint32_t br2 = vm.emit(OP_ALT_CLEAR, 0);
    vm.patch_arg(f_union, static_cast<int32_t>(br2));
    uint32_t f_alt = vm.emit(OP_FORK, 0);
    vm.emit(OP_INDEX_K, k_fallback);
    vm.emit(OP_DUP);
    vm.emit(OP_SELECT); // only truthy passes!
    vm.emit(OP_ALT_MARK, 0);
    vm.emit(OP_SUBEXP_APPEND);

    uint32_t alt_rhs = vm.emit(OP_ALT_TEST, 0);
    vm.patch_arg(f_alt, static_cast<int32_t>(alt_rhs));
    vm.emit(OP_POP);
    vm.emit(OP_LOADK, k_99);
    vm.emit(OP_SUBEXP_APPEND);

    uint32_t e = vm.emit(OP_SUBEXP_END);
    vm.patch_arg(b, static_cast<int32_t>(e));
    vm.emit(OP_YIELD);

    if (!vm.run(p_start, doc) || vm.out_len != 1u) return 0ULL;
    // >10 elements: 15,22, 12,30, 19,25,14, 11,42,18 (10 items) + fallback 99 => 11 items
    if (vm.outputs[0].kind != JV_ARR || vm.outputs[0].arr->len != 11u) return 0ULL;

    return vm.hash_outputs(0x517CC1B727220A95ULL);
}

static const char* TREE_JSON = R"JSON({
  "name": "root",
  "weight": 5,
  "children": [
    {"name": "left", "weight": 12, "leaf": {"val": 7, "extra": [3, 8, {"deep": 21}]}},
    {"name": "right", "weight": 18, "tags": ["a", "b"], "nested": {"x": 4, "y": 11}}
  ],
  "meta": {"version": 2, "flags": [1, 0, true, null, 15]}
})JSON";

uint64_t run_recursive_descent_pipeline(JqVM& vm) {
    Jv doc = parse_json_str(TREE_JSON, strlen(TREE_JSON));
    if (doc.kind != JV_OBJ) return 0ULL;

    vm.reset();
    int32_t k_num = vm.add_const(jv_str_c("number"));
    int32_t k_0   = vm.add_const(jv_int(0));

    // Subroutine `descend`: ., (.[]? | descend)
    uint32_t fn_descend = vm.code_len;
    uint32_t f_rec = vm.emit(OP_FORK, 0);
    vm.emit(OP_RET);
    uint32_t rec_branch = vm.emit(OP_EACH, 1); // optional .[]?
    vm.patch_arg(f_rec, static_cast<int32_t>(rec_branch));
    vm.emit(OP_CALL, static_cast<int32_t>(fn_descend));
    vm.emit(OP_RET);

    // Main: reduce (descend | select(type == "number")) as $x (0; . + $x)
    uint32_t main_pc = vm.code_len;
    vm.emit(OP_LOADK, k_0);
    vm.emit(OP_ACC_STORE, 0); // acc = 0
    uint32_t r_fork = vm.emit(OP_FORK, 0);
    vm.emit(OP_CALL, static_cast<int32_t>(fn_descend));
    vm.emit(OP_DUP);
    vm.emit(OP_TYPE);
    vm.emit(OP_LOADK, k_num);
    vm.emit(OP_EQ);
    vm.emit(OP_SELECT);
    vm.emit(OP_ACC_LOAD, 0);
    vm.emit(OP_ADD);
    vm.emit(OP_ACC_STORE, 0);
    vm.emit(OP_BACKTRACK);
    uint32_t r_end = vm.emit(OP_POP);
    vm.patch_arg(r_fork, static_cast<int32_t>(r_end));
    vm.emit(OP_ACC_LOAD, 0);
    vm.emit(OP_YIELD);

    if (!vm.run(main_pc, doc) || vm.out_len != 1u) return 0ULL;
    // Numbers in TREE_JSON: 5 + 12 + 7 + 3 + 8 + 21 + 18 + 4 + 11 + 2 + 1 + 0 + 15 = 107
    if (vm.outputs[0].kind != JV_INT || vm.outputs[0].i != 107) return 0ULL;

    return vm.hash_outputs(0x243F6A8885A308D3ULL);
}

} // namespace jqvm
