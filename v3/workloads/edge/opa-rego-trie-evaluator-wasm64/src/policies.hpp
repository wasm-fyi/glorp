#pragma once

#include "arena.hpp"

namespace rego {

StrView get_data_json();
StrView get_policy_rego();
Vec<StrView> generate_request_inputs(Arena &arena, uint32_t count);

} // namespace rego
