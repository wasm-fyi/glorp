#include "madgwick.h"
#include <math.h>

static float inv_sqrtf_exact(float x) {
    if (x <= 0.0f) return 0.0f;
    return 1.0f / sqrtf(x);
}

void madgwick_init(MadgwickFilter *f, float beta) {
    f->q0 = 1.0f;
    f->q1 = 0.0f;
    f->q2 = 0.0f;
    f->q3 = 0.0f;
    f->beta = beta;
}

void madgwick_set_quat(MadgwickFilter *f, float q0, float q1, float q2, float q3) {
    float norm = inv_sqrtf_exact(q0 * q0 + q1 * q1 + q2 * q2 + q3 * q3);
    if (norm > 0.0f) {
        f->q0 = q0 * norm;
        f->q1 = q1 * norm;
        f->q2 = q2 * norm;
        f->q3 = q3 * norm;
    } else {
        madgwick_init(f, f->beta);
    }
}

void madgwick_update_imu(MadgwickFilter *f, float gx, float gy, float gz,
                         float ax, float ay, float az, float dt) {
    float q0 = f->q0, q1 = f->q1, q2 = f->q2, q3 = f->q3;

    /* Rate of change of quaternion from gyroscope */
    float qDot1 = 0.5f * (-q1 * gx - q2 * gy - q3 * gz);
    float qDot2 = 0.5f * ( q0 * gx + q2 * gz - q3 * gy);
    float qDot3 = 0.5f * ( q0 * gy - q1 * gz + q3 * gx);
    float qDot4 = 0.5f * ( q0 * gz + q1 * gy - q2 * gx);

    float acc_norm2 = ax * ax + ay * ay + az * az;
    if (acc_norm2 > 1e-10f) {
        float recipNorm = inv_sqrtf_exact(acc_norm2);
        ax *= recipNorm;
        ay *= recipNorm;
        az *= recipNorm;

        float _2q0 = 2.0f * q0;
        float _2q1 = 2.0f * q1;
        float _2q2 = 2.0f * q2;
        float _2q3 = 2.0f * q3;
        float _4q0 = 4.0f * q0;
        float _4q1 = 4.0f * q1;
        float _4q2 = 4.0f * q2;
        float _8q1 = 8.0f * q1;
        float _8q2 = 8.0f * q2;
        float q0q0 = q0 * q0;
        float q1q1 = q1 * q1;
        float q2q2 = q2 * q2;
        float q3q3 = q3 * q3;

        /* Gradient descent corrective step (gravity objective + 3x4 Jacobian) */
        float s0 = _4q0 * q2q2 + _2q2 * ax + _4q0 * q1q1 - _2q1 * ay;
        float s1 = _4q1 * q3q3 - _2q3 * ax + 4.0f * q0q0 * q1 - _2q0 * ay - _4q1 + _8q1 * q1q1 + _8q1 * q2q2 + _4q1 * az;
        float s2 = 4.0f * q0q0 * q2 + _2q0 * ax + _4q2 * q3q3 - _2q3 * ay - _4q2 + _8q2 * q1q1 + _8q2 * q2q2 + _4q2 * az;
        float s3 = 4.0f * q1q1 * q3 - _2q1 * ax + 4.0f * q2q2 * q3 - _2q2 * ay;

        float s_norm2 = s0 * s0 + s1 * s1 + s2 * s2 + s3 * s3;
        if (s_norm2 > 1e-16f) {
            recipNorm = inv_sqrtf_exact(s_norm2);
            s0 *= recipNorm;
            s1 *= recipNorm;
            s2 *= recipNorm;
            s3 *= recipNorm;

            qDot1 -= f->beta * s0;
            qDot2 -= f->beta * s1;
            qDot3 -= f->beta * s2;
            qDot4 -= f->beta * s3;
        }
    }

    q0 += qDot1 * dt;
    q1 += qDot2 * dt;
    q2 += qDot3 * dt;
    q3 += qDot4 * dt;

    float q_norm = inv_sqrtf_exact(q0 * q0 + q1 * q1 + q2 * q2 + q3 * q3);
    f->q0 = q0 * q_norm;
    f->q1 = q1 * q_norm;
    f->q2 = q2 * q_norm;
    f->q3 = q3 * q_norm;
}

void madgwick_update_marg(MadgwickFilter *f, const ImuSample9Dof *s, float dt) {
    float mx = s->mx, my = s->my, mz = s->mz;
    float mag_norm2 = mx * mx + my * my + mz * mz;
    if (mag_norm2 <= 1e-10f) {
        madgwick_update_imu(f, s->gx, s->gy, s->gz, s->ax, s->ay, s->az, dt);
        return;
    }

    float q0 = f->q0, q1 = f->q1, q2 = f->q2, q3 = f->q3;
    float qDot1 = 0.5f * (-q1 * s->gx - q2 * s->gy - q3 * s->gz);
    float qDot2 = 0.5f * ( q0 * s->gx + q2 * s->gz - q3 * s->gy);
    float qDot3 = 0.5f * ( q0 * s->gy - q1 * s->gz + q3 * s->gx);
    float qDot4 = 0.5f * ( q0 * s->gz + q1 * s->gy - q2 * s->gx);

    float ax = s->ax, ay = s->ay, az = s->az;
    float acc_norm2 = ax * ax + ay * ay + az * az;
    if (acc_norm2 > 1e-10f) {
        float recipNorm = inv_sqrtf_exact(acc_norm2);
        ax *= recipNorm;
        ay *= recipNorm;
        az *= recipNorm;

        recipNorm = inv_sqrtf_exact(mag_norm2);
        mx *= recipNorm;
        my *= recipNorm;
        mz *= recipNorm;

        float _2q0mx = 2.0f * q0 * mx;
        float _2q0my = 2.0f * q0 * my;
        float _2q0mz = 2.0f * q0 * mz;
        float _2q1mx = 2.0f * q1 * mx;
        float _2q0 = 2.0f * q0;
        float _2q1 = 2.0f * q1;
        float _2q2 = 2.0f * q2;
        float _2q3 = 2.0f * q3;
        float _2q0q2 = 2.0f * q0 * q2;
        float _2q2q3 = 2.0f * q2 * q3;
        float q0q0 = q0 * q0;
        float q0q1 = q0 * q1;
        float q0q2 = q0 * q2;
        float q0q3 = q0 * q3;
        float q1q1 = q1 * q1;
        float q1q2 = q1 * q2;
        float q1q3 = q1 * q3;
        float q2q2 = q2 * q2;
        float q2q3 = q2 * q3;
        float q3q3 = q3 * q3;

        /* Reference direction of Earth's magnetic field */
        float hx = mx * q0q0 - _2q0my * q3 + _2q0mz * q2 + mx * q1q1 + _2q1 * my * q2 + _2q1 * mz * q3 - mx * q2q2 - mx * q3q3;
        float hy = _2q0mx * q3 + my * q0q0 - _2q0mz * q1 + _2q1mx * q2 - my * q1q1 + my * q2q2 + _2q2 * mz * q3 - my * q3q3;
        float _2bx = sqrtf(hx * hx + hy * hy);
        float _2bz = -_2q0mx * q2 + _2q0my * q1 + mz * q0q0 + _2q1mx * q3 - mz * q1q1 + _2q2 * my * q3 - mz * q2q2 + mz * q3q3;
        float _4bx = 2.0f * _2bx;
        float _4bz = 2.0f * _2bz;

        /* 6-step Jacobian gradient descent corrective step */
        float s0 = -_2q2 * (2.0f * q1q3 - _2q0q2 - ax) + _2q1 * (2.0f * q0q1 + _2q2q3 - ay)
                 - _2bz * q2 * (_2bx * (0.5f - q2q2 - q3q3) + _2bz * (q1q3 - q0q2) - mx)
                 + (-_2bx * q3 + _2bz * q1) * (_2bx * (q1q2 - q0q3) + _2bz * (q0q1 + q2q3) - my)
                 + _2bx * q2 * (_2bx * (q0q2 + q1q3) + _2bz * (0.5f - q1q1 - q2q2) - mz);

        float s1 = _2q3 * (2.0f * q1q3 - _2q0q2 - ax) + _2q0 * (2.0f * q0q1 + _2q2q3 - ay)
                 - 4.0f * q1 * (1.0f - 2.0f * q1q1 - 2.0f * q2q2 - az)
                 + _2bz * q3 * (_2bx * (0.5f - q2q2 - q3q3) + _2bz * (q1q3 - q0q2) - mx)
                 + (_2bx * q2 + _2bz * q0) * (_2bx * (q1q2 - q0q3) + _2bz * (q0q1 + q2q3) - my)
                 + (_2bx * q3 - _4bz * q1) * (_2bx * (q0q2 + q1q3) + _2bz * (0.5f - q1q1 - q2q2) - mz);

        float s2 = -_2q0 * (2.0f * q1q3 - _2q0q2 - ax) + _2q3 * (2.0f * q0q1 + _2q2q3 - ay)
                 - 4.0f * q2 * (1.0f - 2.0f * q1q1 - 2.0f * q2q2 - az)
                 + (-_4bx * q2 - _2bz * q0) * (_2bx * (0.5f - q2q2 - q3q3) + _2bz * (q1q3 - q0q2) - mx)
                 + (_2bx * q1 + _2bz * q3) * (_2bx * (q1q2 - q0q3) + _2bz * (q0q1 + q2q3) - my)
                 + (_2bx * q0 - _4bz * q2) * (_2bx * (q0q2 + q1q3) + _2bz * (0.5f - q1q1 - q2q2) - mz);

        float s3 = _2q1 * (2.0f * q1q3 - _2q0q2 - ax) + _2q2 * (2.0f * q0q1 + _2q2q3 - ay)
                 + (-_4bx * q3 + _2bz * q1) * (_2bx * (0.5f - q2q2 - q3q3) + _2bz * (q1q3 - q0q2) - mx)
                 + (-_2bx * q0 + _2bz * q2) * (_2bx * (q1q2 - q0q3) + _2bz * (q0q1 + q2q3) - my)
                 + _2bx * q1 * (_2bx * (q0q2 + q1q3) + _2bz * (0.5f - q1q1 - q2q2) - mz);

        float s_norm2 = s0 * s0 + s1 * s1 + s2 * s2 + s3 * s3;
        if (s_norm2 > 1e-16f) {
            recipNorm = inv_sqrtf_exact(s_norm2);
            s0 *= recipNorm;
            s1 *= recipNorm;
            s2 *= recipNorm;
            s3 *= recipNorm;

            qDot1 -= f->beta * s0;
            qDot2 -= f->beta * s1;
            qDot3 -= f->beta * s2;
            qDot4 -= f->beta * s3;
        }
    }

    q0 += qDot1 * dt;
    q1 += qDot2 * dt;
    q2 += qDot3 * dt;
    q3 += qDot4 * dt;

    float q_norm = inv_sqrtf_exact(q0 * q0 + q1 * q1 + q2 * q2 + q3 * q3);
    f->q0 = q0 * q_norm;
    f->q1 = q1 * q_norm;
    f->q2 = q2 * q_norm;
    f->q3 = q3 * q_norm;
}

float quat_angle_error_rad(const MadgwickFilter *f, const Quat4f *q_true) {
    float dot = f->q0 * q_true->q0 + f->q1 * q_true->q1 +
                f->q2 * q_true->q2 + f->q3 * q_true->q3;
    if (dot < 0.0f) dot = -dot;
    if (dot > 1.0f) dot = 1.0f;
    /* 2 * acos(dot) approximated safely via 2 * atan2(sqrt(1-dot^2), dot) */
    float sin_half = sqrtf(1.0f - dot * dot);
    return (float)(2.0 * atan2((double)sin_half, (double)dot));
}

void quat_to_euler(const MadgwickFilter *f, float *roll, float *pitch, float *yaw) {
    float q0 = f->q0, q1 = f->q1, q2 = f->q2, q3 = f->q3;
    *roll = (float)atan2((double)(2.0f * (q0 * q1 + q2 * q3)),
                         (double)(1.0f - 2.0f * (q1 * q1 + q2 * q2)));
    float sinp = 2.0f * (q0 * q2 - q3 * q1);
    if (sinp >= 1.0f) *pitch = (float)(M_PI * 0.5);
    else if (sinp <= -1.0f) *pitch = (float)(-M_PI * 0.5);
    else *pitch = (float)atan2((double)sinp, (double)sqrtf(1.0f - sinp * sinp));
    *yaw = (float)atan2((double)(2.0f * (q0 * q3 + q1 * q2)),
                        (double)(1.0f - 2.0f * (q2 * q2 + q3 * q3)));
}
