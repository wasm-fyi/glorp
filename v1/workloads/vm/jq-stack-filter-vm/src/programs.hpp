#pragma once
#include "vm.hpp"

namespace jqvm {

uint64_t run_orders_pipeline(JqVM& vm);
uint64_t run_matrix_backtrack_pipeline(JqVM& vm);
uint64_t run_recursive_descent_pipeline(JqVM& vm);

} // namespace jqvm
