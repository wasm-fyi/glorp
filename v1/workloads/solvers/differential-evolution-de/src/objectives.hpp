#pragma once
#include <stdint.h>

enum class ObjKind : uint8_t {
    Rastrigin = 0,
    Ackley = 1,
    Rosenbrock = 2,
    Griewank = 3,
    Schwefel = 4,
    Levy = 5
};

struct ProblemSpec {
    ObjKind kind;
    uint32_t dim;
    double lb;
    double ub;
    double shift[24];
    double rot[24 * 24]; // Orthogonal Givens rotation matrix
    bool useRotation;
};

void initProblemSpec(ProblemSpec& spec, ObjKind kind, uint32_t dim, uint64_t seed);
double evaluateObjective(const ProblemSpec& spec, const double* x);
