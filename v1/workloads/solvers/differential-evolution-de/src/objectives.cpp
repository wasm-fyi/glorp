#include "objectives.hpp"
#include "glorp_shim.h"
#include <math.h>

void initProblemSpec(ProblemSpec& spec, ObjKind kind, uint32_t dim, uint64_t seed) {
    spec.kind = kind;
    spec.dim = dim;
    spec.useRotation = (kind == ObjKind::Rastrigin || kind == ObjKind::Ackley || kind == ObjKind::Griewank);

    switch (kind) {
        case ObjKind::Rastrigin:  spec.lb = -5.12;  spec.ub = 5.12;  break;
        case ObjKind::Ackley:     spec.lb = -32.0;  spec.ub = 32.0;  break;
        case ObjKind::Rosenbrock: spec.lb = -10.0;  spec.ub = 10.0;  break;
        case ObjKind::Griewank:   spec.lb = -100.0; spec.ub = 100.0; break;
        case ObjKind::Schwefel:   spec.lb = -500.0; spec.ub = 500.0; break;
        case ObjKind::Levy:       spec.lb = -10.0;  spec.ub = 10.0;  break;
    }

    uint64_t st = seed;
    double span = spec.ub - spec.lb;
    for (uint32_t i = 0; i < dim; i++) {
        double u = (double)(glorp_splitmix64(&st) >> 11) * (1.0 / 9007199254740992.0);
        // Keep optimum interior to domain
        spec.shift[i] = (u - 0.5) * 0.4 * span;
    }

    // Identity + deterministic Givens rotations for non-separable rotated landscape
    for (uint32_t i = 0; i < dim; i++) {
        for (uint32_t j = 0; j < dim; j++) {
            spec.rot[i * dim + j] = (i == j) ? 1.0 : 0.0;
        }
    }

    if (spec.useRotation) {
        for (uint32_t k = 0; k < dim * 2; k++) {
            uint32_t p = (uint32_t)(glorp_splitmix64(&st) % dim);
            uint32_t q = (uint32_t)(glorp_splitmix64(&st) % dim);
            if (p == q) continue;
            double theta = ((double)(glorp_splitmix64(&st) >> 11) * (1.0 / 9007199254740992.0) - 0.5) * M_PI;
            double c = cos(theta);
            double s = sin(theta);
            for (uint32_t r = 0; r < dim; r++) {
                double rp = spec.rot[r * dim + p];
                double rq = spec.rot[r * dim + q];
                spec.rot[r * dim + p] = c * rp - s * rq;
                spec.rot[r * dim + q] = s * rp + c * rq;
            }
        }
    }
}

double evaluateObjective(const ProblemSpec& spec, const double* x) {
    uint32_t d = spec.dim;
    double z[24];
    if (spec.useRotation) {
        double dx[24];
        for (uint32_t i = 0; i < d; i++) dx[i] = x[i] - spec.shift[i];
        for (uint32_t i = 0; i < d; i++) {
            double acc = 0.0;
            const double* row = &spec.rot[i * d];
            for (uint32_t j = 0; j < d; j++) acc += row[j] * dx[j];
            z[i] = acc;
        }
    } else {
        for (uint32_t i = 0; i < d; i++) z[i] = x[i] - spec.shift[i];
    }

    switch (spec.kind) {
        case ObjKind::Rastrigin: {
            double sum = 10.0 * (double)d;
            for (uint32_t i = 0; i < d; i++) {
                sum += z[i] * z[i] - 10.0 * cos(2.0 * M_PI * z[i]);
            }
            return sum;
        }
        case ObjKind::Ackley: {
            double s1 = 0.0, s2 = 0.0;
            for (uint32_t i = 0; i < d; i++) {
                s1 += z[i] * z[i];
                s2 += cos(2.0 * M_PI * z[i]);
            }
            double invD = 1.0 / (double)d;
            return -20.0 * exp(-0.2 * sqrt(s1 * invD)) - exp(s2 * invD) + 20.0 + M_E;
        }
        case ObjKind::Rosenbrock: {
            double sum = 0.0;
            for (uint32_t i = 0; i + 1 < d; i++) {
                double zi = z[i] + 1.0;
                double znext = z[i + 1] + 1.0;
                double t1 = znext - zi * zi;
                double t2 = zi - 1.0;
                sum += 100.0 * t1 * t1 + t2 * t2;
            }
            return sum;
        }
        case ObjKind::Griewank: {
            double s = 0.0;
            double p = 1.0;
            for (uint32_t i = 0; i < d; i++) {
                s += (z[i] * z[i]) / 4000.0;
                p *= cos(z[i] / sqrt((double)(i + 1)));
            }
            return 1.0 + s - p;
        }
        case ObjKind::Schwefel: {
            double sum = 418.9829 * (double)d;
            for (uint32_t i = 0; i < d; i++) {
                // Clamp within domain for Schwefel
                double v = x[i];
                if (v < -500.0) v = -500.0;
                if (v > 500.0) v = 500.0;
                sum -= v * sin(sqrt(fabs(v)));
            }
            return sum;
        }
        case ObjKind::Levy: {
            double w[24];
            for (uint32_t i = 0; i < d; i++) {
                w[i] = 1.0 + (z[i] - 1.0) * 0.25;
            }
            double s0 = sin(M_PI * w[0]);
            double sum = s0 * s0;
            for (uint32_t i = 0; i + 1 < d; i++) {
                double wi = w[i] - 1.0;
                double si = sin(M_PI * w[i] + 1.0);
                sum += wi * wi * (1.0 + 10.0 * si * si);
            }
            double wd = w[d - 1] - 1.0;
            double sd = sin(2.0 * M_PI * w[d - 1]);
            sum += wd * wd * (1.0 + sd * sd);
            return sum;
        }
    }
    return 0.0;
}
