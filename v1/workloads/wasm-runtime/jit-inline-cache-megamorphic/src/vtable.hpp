#pragma once
#include <stdint.h>

namespace ic {

static constexpr uint32_t NUM_CLASSES = 64;

struct ObjHeader;

using EvalFn      = uint64_t (*)(const ObjHeader *self, uint64_t arg);
using TransformFn = void     (*)(ObjHeader *self, uint32_t delta);
using CombineFn   = uint64_t (*)(const ObjHeader *self, const ObjHeader *other);
using WeightFn    = uint32_t (*)(const ObjHeader *self);

struct VTable {
    uint32_t type_id;
    uint32_t family;
    EvalFn eval;
    TransformFn transform;
    CombineFn combine;
    WeightFn weight;
};

struct ObjHeader {
    const VTable *vptr;
    uint32_t id;
    uint32_t state;
    uint64_t acc;
};

// Concrete object extending ObjHeader with per-class payload fields
struct PolyObject {
    ObjHeader hdr;
    uint64_t aux0;
    uint64_t aux1;
    uint32_t coeff;
    uint32_t mask;
};

} // namespace ic
