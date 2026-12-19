#pragma once
#include <stdint.h>
#include "objectives.hpp"

struct JadeConfig {
    uint32_t popSize;
    uint32_t generations;
    double pTop;     // e.g. 0.1
    double cAdapt;   // e.g. 0.1
    uint64_t seed;
};

struct JadeResult {
    double initBest;
    double finalBest;
    double finalMuF;
    double finalMuCR;
    uint32_t evaluations;
    uint32_t archiveSize;
    double bestVec[24];
};

JadeResult runJade(const ProblemSpec& spec, const JadeConfig& cfg);
