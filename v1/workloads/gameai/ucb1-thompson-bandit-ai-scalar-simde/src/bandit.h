#ifndef BANDIT_H
#define BANDIT_H

#include <stdint.h>

#define NUM_ARMS 12
#define FEAT_DIM 16

typedef struct {
    _Alignas(16) float a_inv[NUM_ARMS][FEAT_DIM][FEAT_DIM];
    _Alignas(16) float b[NUM_ARMS][FEAT_DIM];
    _Alignas(16) float theta[NUM_ARMS][FEAT_DIM];
    uint32_t pulls[NUM_ARMS];
    float alpha;
    float lambda;
    float total_reward;
} LinUcbAgent;

typedef struct {
    float alpha_post[NUM_ARMS];
    float beta_post[NUM_ARMS];
    uint32_t pulls[NUM_ARMS];
    float discount;
    float total_reward;
} ThompsonAgent;

typedef struct {
    float sum_r[NUM_ARMS];
    float sum_r2[NUM_ARMS];
    uint32_t pulls[NUM_ARMS];
    uint32_t total_steps;
    float total_reward;
} Ucb1TunedAgent;

void linucb_init(LinUcbAgent *ag, float alpha, float lambda);
int linucb_select(LinUcbAgent *ag, const float *x);
void linucb_update(LinUcbAgent *ag, int arm, const float *x, float reward);

void thompson_init(ThompsonAgent *ag, float discount);
int thompson_select(ThompsonAgent *ag, uint64_t *rng);
void thompson_update(ThompsonAgent *ag, int arm, float reward);

void ucb1_init(Ucb1TunedAgent *ag);
int ucb1_select(Ucb1TunedAgent *ag);
void ucb1_update(Ucb1TunedAgent *ag, int arm, float reward);

#endif
