#ifndef PTP_H
#define PTP_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>
#include <string.h>
#include <wasm_simd128.h>
#include "glorp_shim.h"

#define MAX_FOREIGN_MASTERS 8

typedef enum {
    PTP_STATE_LISTENING = 4,
    PTP_STATE_MASTER = 6,
    PTP_STATE_PASSIVE = 7,
    PTP_STATE_UNCALIBRATED = 8,
    PTP_STATE_SLAVE = 9
} ptp_port_state_t;

typedef struct {
    uint8_t  clock_class;
    uint8_t  clock_accuracy;
    uint16_t offset_scaled_log_variance;
} ptp_clock_quality_t;

typedef struct {
    uint8_t             priority1;
    ptp_clock_quality_t quality;
    uint8_t             priority2;
    uint8_t             clock_id[8];
    uint16_t            steps_removed;
    uint16_t            src_port_id;
    uint8_t             domain;
    uint8_t             announce_rx;
    bool                active;
} ptp_announce_ds_t;

typedef struct {
    int32_t master_idx;
    int32_t port_state;
} bmca_decision_t;

typedef struct {
    double   kp;
    double   ki;
    double   integral_ppb;
    double   freq_ppb;
    double   offset_ewma_ns;
    double   delay_ewma_ns;
    float    hist_off[4];
    uint32_t hist_pos;
    uint32_t lock_streak;
    bool     locked;
} ptp_servo_t;

typedef struct {
    int64_t  offset_ns;
    int32_t  freq_ppb;
    int32_t  dac_step;
} servo_step_t;

bmca_decision_t ptp_run_bmca(const ptp_announce_ds_t *local_ds,
                             const ptp_announce_ds_t *foreign,
                             int count);

void ptp_servo_init(ptp_servo_t *s, double kp, double ki);

servo_step_t ptp_servo_update(ptp_servo_t *s,
                              int64_t t1_ns, int64_t t2_ns,
                              int64_t t3_ns, int64_t t4_ns);

#endif
