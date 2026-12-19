#pragma once

#include "arena.hpp"

namespace js2020 {

struct TestCase {
    uint8_t schema_idx;
    bool expected_valid;
    StrView json_text;
};

constexpr uint32_t kNumSchemas = 4;
StrView get_schema_json(uint32_t index);
Vec<TestCase> generate_corpus(Arena &arena);

} // namespace js2020
