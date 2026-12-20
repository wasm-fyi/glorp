module odometry;

import mecanum;

const double PI = 3.14159265358979323846;
const double TWO_PI = 6.28318530717958647692;
const double HALF_PI = 1.57079632679489661923;

struct Pose2D {
    double x;
    double y;
    double theta;
}

fn double reduce_pi(double x) {
    long k = (long)(x / TWO_PI);
    x -= (double)k * TWO_PI;
    while (x > PI) x -= TWO_PI;
    while (x < -PI) x += TWO_PI;
    return x;
}

fn double odom_sin(double x) {
    x = reduce_pi(x);
    if (x > HALF_PI) {
        x = PI - x;
    } else if (x < -HALF_PI) {
        x = -PI - x;
    }
    double x2 = x * x;
    double term = x;
    double sum = x;
    for (int k = 1; k <= 9; k++) {
        term *= -x2 / (double)((2 * k) * (2 * k + 1));
        sum += term;
    }
    return sum;
}

fn double odom_cos(double x) {
    return odom_sin(x + HALF_PI);
}

// Exact SE(2) exponential-map dead-reckoning integration of body twist over dt.
fn void pose_integrate_twist(Pose2D* p, Twist2D body_twist, double dt) {
    double dx_b = body_twist.vx * dt;
    double dy_b = body_twist.vy * dt;
    double dth = body_twist.omega * dt;

    double sinc_th = 1.0;
    double one_minus_cos_div_th = 0.0;
    if (mecanum::m_fabs(dth) > 1e-6) {
        sinc_th = odom_sin(dth) / dth;
        one_minus_cos_div_th = (1.0 - odom_cos(dth)) / dth;
    } else {
        double d2 = dth * dth;
        sinc_th = 1.0 - d2 / 6.0;
        one_minus_cos_div_th = 0.5 * dth - (d2 * dth) / 24.0;
    }

    // Body displacement in local frame before rotation by p.theta
    double lx = sinc_th * dx_b - one_minus_cos_div_th * dy_b;
    double ly = one_minus_cos_div_th * dx_b + sinc_th * dy_b;

    double c = odom_cos(p.theta);
    double s = odom_sin(p.theta);
    p.x += c * lx - s * ly;
    p.y += s * lx + c * ly;
    p.theta = reduce_pi(p.theta + dth);
}

// Transform world-frame velocity command into robot body frame.
fn Twist2D world_to_body_twist(double theta, Twist2D world_cmd) {
    double c = odom_cos(theta);
    double s = odom_sin(theta);
    return (Twist2D) {
        c * world_cmd.vx + s * world_cmd.vy,
       -s * world_cmd.vx + c * world_cmd.vy,
        world_cmd.omega,
    };
}
