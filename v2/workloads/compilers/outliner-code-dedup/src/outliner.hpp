#pragma once

#include "ir.hpp"
#include "suffix_tree.hpp"

struct OutlinerStats {
    int32_t outlined_helpers;
    int32_t call_sites_replaced;
    int32_t initial_insts;
    int32_t final_insts;
    int32_t st_candidates_seen;
};

OutlinerStats run_ir_outliner(Module *m);
