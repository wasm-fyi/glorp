#include "ekf.h"
#include "glorp_shim.h"
#include "xxhash.h"

#define NUM_STEPS 360

uint64_t benchmark(void) {
    glorp_heap_reset();

    SensorFrame *frames = (SensorFrame *)glorp_malloc(NUM_STEPS * sizeof(SensorFrame));
    EkfState *ekf = (EkfState *)glorp_malloc(sizeof(EkfState));
    if (!frames || !ekf) return 0xDEAD0001ULL;

    const double dt = 0.005; /* 200 Hz IMU */
    sensors_generate(frames, NUM_STEPS, dt);
    ekf_init(ekf);

    /* Align initial pose to trajectory start */
    ekf->x[3] = 2.6;
    ekf->x[4] = 3.25;
    ekf->x[5] = 0.3;
    ekf->x[8] = 0.90;

    XXH64_state_t *xh = XXH64_createState();
    XXH64_reset(xh, 0x9E3779B97F4A7C15ULL);

    for (size_t k = 0; k < NUM_STEPS; ++k) {
        ekf_predict(ekf, &frames[k], dt);

        double nis_odom = 0.0;
        double nis_gps = 0.0;
        if (frames[k].has_odom) {
            nis_odom = ekf_update_odom(ekf, frames[k].odom_vx, frames[k].odom_vy, frames[k].odom_vz, 0.025);
        }
        if (frames[k].has_gps) {
            nis_gps = ekf_update_gps_baro(ekf, frames[k].gps_x, frames[k].gps_y, frames[k].baro_z, 0.08, 0.03);
        }

        int32_t qbuf[8];
        for (int i = 0; i < 6; ++i) {
            qbuf[i] = (int32_t)(ekf->x[i] * 10000.0);
        }
        qbuf[6] = (int32_t)(ekf->x[8] * 10000.0);
        qbuf[7] = (int32_t)((nis_odom + nis_gps + ekf->P[0][0] + ekf->P[6][6]) * 10000.0);
        XXH64_update(xh, qbuf, sizeof(qbuf));
    }

    uint64_t digest = XXH64_digest(xh);
    XXH64_freeState(xh);
    return digest;
}
