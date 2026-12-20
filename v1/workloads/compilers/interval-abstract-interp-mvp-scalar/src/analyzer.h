#ifndef ABS_ANALYZER_H
#define ABS_ANALYZER_H

#include "cfg.h"

typedef struct {
    bool   reachable;
    AbsVal vars[MAX_VARS];
} AbsEnv;

typedef struct {
    int32_t total_checks;
    int32_t eliminated_checks;
    int32_t retained_checks;
    int32_t aligned4_proofs;
    int32_t widen_iters;
    int32_t narrow_iters;
} AnalysisStats;

typedef void (*TransferHook)(const IRInst *ins, AbsEnv *env);

AnalysisStats analyze_and_elim_bounds(IRCFG *c, AbsEnv *out_envs);

#endif
