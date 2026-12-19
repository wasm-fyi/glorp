#pragma once
#include <stdint.h>
#include "cassowary.hpp"

struct LayoutResult {
    uint64_t hash;
    uint64_t pivots;
    uint64_t dualPivots;
    uint32_t verifiedChecks;
};

LayoutResult runJsonLayoutSpec(const char* jsonStr, size_t jsonLen);
LayoutResult runResponsiveDashboardDragSuite();
