#ifndef CLEARING_H
#define CLEARING_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#define CL_NUM_BANKS 24
#define CL_MAX_QUEUE 512

typedef enum {
    TX_QUEUED = 0,
    TX_SETTLED_RTGS = 1,
    TX_SETTLED_BILATERAL = 2,
    TX_SETTLED_CYCLE = 3,
    TX_SETTLED_LSM = 4
} TxStatus;

typedef struct {
    uint32_t id;
    uint16_t sender;
    uint16_t receiver;
    int64_t  amount;
    uint8_t  priority; /* 0 = urgent, 1 = normal */
    uint8_t  status;
    uint16_t tick;
} PaymentTx;

typedef struct {
    int64_t  balance[CL_NUM_BANKS];
    int64_t  credit_limit[CL_NUM_BANKS];
    int64_t  obl[CL_NUM_BANKS][CL_NUM_BANKS];
    PaymentTx queue[CL_MAX_QUEUE];
    uint32_t queue_len;
    int64_t  settled_rtgs;
    int64_t  settled_bilateral;
    int64_t  settled_cycle;
    int64_t  settled_lsm;
    uint32_t cycles_cleared;
    uint32_t lsm_rounds;
} ClearingEngine;

void clearing_init(ClearingEngine *eng);
void clearing_submit(ClearingEngine *eng, uint16_t sender, uint16_t receiver, int64_t amount, uint8_t priority, uint16_t tick);
uint32_t clearing_run_rtgs_pass(ClearingEngine *eng);
uint32_t clearing_run_bilateral_offset(ClearingEngine *eng);
uint32_t clearing_run_cycle_elimination(ClearingEngine *eng);
uint32_t clearing_run_lsm_batch(ClearingEngine *eng);

#endif
