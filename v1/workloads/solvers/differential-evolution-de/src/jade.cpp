#include "jade.hpp"
#include "rng.hpp"
#include "glorp_shim.h"

static void sortIndicesByFitness(uint32_t* order, const double* fitness, uint32_t n) {
    // Simple deterministic insertion/shell sort for NP <= 128
    for (uint32_t i = 1; i < n; i++) {
        uint32_t key = order[i];
        double kf = fitness[key];
        uint32_t j = i;
        while (j > 0 && fitness[order[j - 1]] > kf) {
            order[j] = order[j - 1];
            j--;
        }
        order[j] = key;
    }
}

JadeResult runJade(const ProblemSpec& spec, const JadeConfig& cfg) {
    uint32_t NP = cfg.popSize;
    uint32_t D = spec.dim;
    DetRng rng(cfg.seed);

    double* pop = (double*)glorp_malloc((size_t)NP * D * sizeof(double));
    double* archive = (double*)glorp_malloc((size_t)NP * D * sizeof(double));
    double* trial = (double*)glorp_malloc((size_t)NP * D * sizeof(double));
    double* fitness = (double*)glorp_malloc((size_t)NP * sizeof(double));
    double* trialFit = (double*)glorp_malloc((size_t)NP * sizeof(double));
    double* fVals = (double*)glorp_malloc((size_t)NP * sizeof(double));
    double* crVals = (double*)glorp_malloc((size_t)NP * sizeof(double));
    double* sF = (double*)glorp_malloc((size_t)NP * sizeof(double));
    double* sCR = (double*)glorp_malloc((size_t)NP * sizeof(double));
    uint32_t* order = (uint32_t*)glorp_malloc((size_t)NP * sizeof(uint32_t));

    uint32_t archLen = 0;
    uint32_t evals = 0;
    double muF = 0.5;
    double muCR = 0.5;

    // Initialize population uniformly in [lb, ub]^D
    double span = spec.ub - spec.lb;
    for (uint32_t i = 0; i < NP; i++) {
        for (uint32_t j = 0; j < D; j++) {
            pop[i * D + j] = spec.lb + rng.nextUniform01() * span;
        }
        fitness[i] = evaluateObjective(spec, &pop[i * D]);
        order[i] = i;
        evals++;
    }
    sortIndicesByFitness(order, fitness, NP);

    JadeResult res{};
    res.initBest = fitness[order[0]];

    uint32_t pCount = (uint32_t)((double)NP * cfg.pTop);
    if (pCount < 2) pCount = 2;
    if (pCount > NP) pCount = NP;

    for (uint32_t gen = 0; gen < cfg.generations; gen++) {
        sortIndicesByFitness(order, fitness, NP);

        // Generate trial vectors via DE/current-to-pbest/1/bin
        for (uint32_t i = 0; i < NP; i++) {
            double cr = rng.nextNormal(muCR, 0.1);
            if (cr < 0.0) cr = 0.0;
            if (cr > 1.0) cr = 1.0;

            double f = 0.0;
            for (uint32_t tries = 0; tries < 32; tries++) {
                f = rng.nextCauchy(muF, 0.1);
                if (f > 0.0) break;
            }
            if (f <= 0.0) f = muF;
            if (f > 1.0) f = 1.0;

            fVals[i] = f;
            crVals[i] = cr;

            uint32_t pbestIdx = order[rng.nextBound(pCount)];
            uint32_t r1 = rng.nextBound(NP);
            while (r1 == i) r1 = rng.nextBound(NP);

            uint32_t unionSize = NP + archLen;
            uint32_t r2 = rng.nextBound(unionSize);
            while (r2 == i || r2 == r1) r2 = rng.nextBound(unionSize);

            const double* xi = &pop[i * D];
            const double* xp = &pop[pbestIdx * D];
            const double* xr1 = &pop[r1 * D];
            const double* xr2 = (r2 < NP) ? &pop[r2 * D] : &archive[(r2 - NP) * D];
            double* ui = &trial[i * D];

            uint32_t jRand = rng.nextBound(D);
            for (uint32_t j = 0; j < D; j++) {
                if (j == jRand || rng.nextUniform01() < cr) {
                    double v = xi[j] + f * (xp[j] - xi[j]) + f * (xr1[j] - xr2[j]);
                    if (v < spec.lb) v = 0.5 * (spec.lb + xi[j]);
                    else if (v > spec.ub) v = 0.5 * (spec.ub + xi[j]);
                    ui[j] = v;
                } else {
                    ui[j] = xi[j];
                }
            }
            trialFit[i] = evaluateObjective(spec, ui);
            evals++;
        }

        // Greedy selection, external archive update, and JADE parameter adaptation
        uint32_t sCount = 0;
        for (uint32_t i = 0; i < NP; i++) {
            if (trialFit[i] <= fitness[i]) {
                if (trialFit[i] < fitness[i]) {
                    // Add replaced parent pop[i] to archive A
                    if (archLen < NP) {
                        for (uint32_t j = 0; j < D; j++) archive[archLen * D + j] = pop[i * D + j];
                        archLen++;
                    } else {
                        uint32_t rep = rng.nextBound(NP);
                        for (uint32_t j = 0; j < D; j++) archive[rep * D + j] = pop[i * D + j];
                    }
                    sF[sCount] = fVals[i];
                    sCR[sCount] = crVals[i];
                    sCount++;
                }
                for (uint32_t j = 0; j < D; j++) pop[i * D + j] = trial[i * D + j];
                fitness[i] = trialFit[i];
            }
        }

        if (sCount > 0) {
            double sumCR = 0.0, sumF1 = 0.0, sumF2 = 0.0;
            for (uint32_t k = 0; k < sCount; k++) {
                sumCR += sCR[k];
                sumF1 += sF[k];
                sumF2 += sF[k] * sF[k];
            }
            double meanCR = sumCR / (double)sCount;
            double lehmerF = (sumF1 > 1e-12) ? (sumF2 / sumF1) : muF;
            muCR = (1.0 - cfg.cAdapt) * muCR + cfg.cAdapt * meanCR;
            muF = (1.0 - cfg.cAdapt) * muF + cfg.cAdapt * lehmerF;
        }
    }

    sortIndicesByFitness(order, fitness, NP);
    uint32_t bestIdx = order[0];
    res.finalBest = fitness[bestIdx];
    res.finalMuF = muF;
    res.finalMuCR = muCR;
    res.evaluations = evals;
    res.archiveSize = archLen;
    for (uint32_t j = 0; j < D; j++) res.bestVec[j] = pop[bestIdx * D + j];

    glorp_free(pop);
    glorp_free(archive);
    glorp_free(trial);
    glorp_free(fitness);
    glorp_free(trialFit);
    glorp_free(fVals);
    glorp_free(crVals);
    glorp_free(sF);
    glorp_free(sCR);
    glorp_free(order);
    return res;
}
