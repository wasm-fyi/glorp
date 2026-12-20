#ifndef OPW_KINEMATICS_HPP
#define OPW_KINEMATICS_HPP

#include <stdint.h>

struct Mat4 {
    double m[16]; // row-major 4x4 homogeneous transform
};

struct OpwParams {
    double a1;
    double a2;
    double b;
    double c1;
    double c2;
    double c3;
    double c4;
    double offsets[6];
    int8_t sign_corrections[6];
    double q_min[6];
    double q_max[6];
};

struct OpwSolutions {
    double q[8][6];
    bool valid[8];
    uint8_t valid_count;
};

void forward_kinematics(const OpwParams &p, const double q[6], Mat4 &T_out);
void inverse_kinematics(const OpwParams &p, const Mat4 &T, OpwSolutions &out);
double se3_frobenius_error(const Mat4 &a, const Mat4 &b);
int select_nearest_solution(const OpwParams &p, const OpwSolutions &sols, const double q_prev[6]);

#endif
