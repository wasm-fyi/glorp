module kb_model;

import math_approx;

const int WIDTH = 160;
const int HEIGHT = 120;
const int PIXELS = WIDTH * HEIGHT;

struct KannalaBrandtLens {
    // Distorted fisheye camera intrinsics
    double fx;
    double fy;
    double cx;
    double cy;
    double k1;
    double k2;
    double k3;
    double k4;
    // Target rectified virtual pinhole intrinsics
    double pfx;
    double pfy;
    double pcx;
    double pcy;
    // Virtual camera pitch/yaw rotation (radians)
    double pitch;
    double yaw;
}

struct WarpEntry {
    int u_q16;
    int v_q16;
    int base_offset;
    short frac_x; // [0..256]
    short frac_y; // [0..256]
    char valid;
}

struct UndistortWorkspace {
    char[PIXELS * 4] src_rgba;
    char[PIXELS * 4] dst_rgba;
    WarpEntry[PIXELS] warp_lut;
    ulong valid_pixels;
    ulong oob_pixels;
}

fn char clamp_u8(int v) @inline {
    if (v < 0) { return 0; }
    if (v > 255) { return 255; }
    return (char)v;
}

// Forward Kannala-Brandt projection: 3D camera ray (rx, ry, rz) -> distorted pixel (ud, vd)
fn void project_kb_ray(
    KannalaBrandtLens* lens,
    double rx,
    double ry,
    double rz,
    double* out_u,
    double* out_v
) @inline {
    double r = math_approx::sqrt_f64(rx * rx + ry * ry);
    if (r < 1e-10) {
        *out_u = lens.cx;
        *out_v = lens.cy;
        return;
    }
    double theta = math_approx::atan2_f64(r, rz);
    double t2 = theta * theta;
    double t4 = t2 * t2;
    double t6 = t4 * t2;
    double t8 = t4 * t4;
    double theta_d = theta * (1.0 + lens.k1 * t2 + lens.k2 * t4 + lens.k3 * t6 + lens.k4 * t8);
    double scale = theta_d / r;
    *out_u = lens.fx * (scale * rx) + lens.cx;
    *out_v = lens.fy * (scale * ry) + lens.cy;
}

// Precomputes the fixed-point Q16.16 UV warp table for every pixel in the rectified output.
fn void build_kb_warp_lut(UndistortWorkspace* ws, KannalaBrandtLens* lens) {
    double cy = math_approx::cos_f64(lens.yaw);
    double sy = math_approx::sin_f64(lens.yaw);
    double cp = math_approx::cos_f64(lens.pitch);
    double sp = math_approx::sin_f64(lens.pitch);

    ws.valid_pixels = 0;
    ws.oob_pixels = 0;

    for (int py = 0; py < HEIGHT; py++) {
        double ny = ((double)py - lens.pcy) / lens.pfy;
        for (int px = 0; px < WIDTH; px++) {
            double nx = ((double)px - lens.pcx) / lens.pfx;

            // Rotate ray by (yaw, pitch)
            double x1 = cy * nx + sy * 1.0;
            double z1 = -sy * nx + cy * 1.0;
            double y2 = cp * ny - sp * z1;
            double z2 = sp * ny + cp * z1;

            double ud, vd;
            project_kb_ray(lens, x1, y2, z2, &ud, &vd);

            int u_q16 = math_approx::round_i32(ud * 65536.0);
            int v_q16 = math_approx::round_i32(vd * 65536.0);

            int ix = u_q16 >> 16;
            int iy = v_q16 >> 16;

            int idx = py * WIDTH + px;
            ws.warp_lut[idx].u_q16 = u_q16;
            ws.warp_lut[idx].v_q16 = v_q16;

            if (ix >= 0 && ix < WIDTH - 1 && iy >= 0 && iy < HEIGHT - 1) {
                ws.warp_lut[idx].base_offset = (iy * WIDTH + ix) * 4;
                ws.warp_lut[idx].frac_x = (short)((u_q16 >> 8) & 255);
                ws.warp_lut[idx].frac_y = (short)((v_q16 >> 8) & 255);
                ws.warp_lut[idx].valid = 1;
                ws.valid_pixels++;
            } else {
                ws.warp_lut[idx].base_offset = 0;
                ws.warp_lut[idx].frac_x = 0;
                ws.warp_lut[idx].frac_y = 0;
                ws.warp_lut[idx].valid = 0;
                ws.oob_pixels++;
            }
        }
    }
}

// Synthesizes a distorted fisheye frame directly by inverting the pixel ray through Kannala-Brandt
// onto a synthetic world with straight architectural grid lines, horizon, and target fiducials.
fn void synthesize_fisheye_frame(UndistortWorkspace* ws, KannalaBrandtLens* lens, int variant) {
    for (int v = 0; v < HEIGHT; v++) {
        double y_d = ((double)v - lens.cy) / lens.fy;
        for (int u = 0; u < WIDTH; u++) {
            double x_d = ((double)u - lens.cx) / lens.fx;
            double theta_d = math_approx::sqrt_f64(x_d * x_d + y_d * y_d);

            // Solve theta_d = theta*(1 + k1*theta^2 + ...) via 6 Newton iterations
            double theta = theta_d;
            if (theta_d > 1e-8) {
                for (int it = 0; it < 6; it++) {
                    double t2 = theta * theta;
                    double t4 = t2 * t2;
                    double t6 = t4 * t2;
                    double t8 = t4 * t4;
                    double f = theta * (1.0 + lens.k1 * t2 + lens.k2 * t4 + lens.k3 * t6 + lens.k4 * t8) - theta_d;
                    double df = 1.0 + 3.0 * lens.k1 * t2 + 5.0 * lens.k2 * t4 + 7.0 * lens.k3 * t6 + 9.0 * lens.k4 * t8;
                    if (math_approx::abs_f64(df) > 1e-6) {
                        theta -= f / df;
                    }
                }
            }

            int idx = (v * WIDTH + u) * 4;
            if (theta >= math_approx::HALF_PI - 0.03) {
                // Outside hemispherical FOV vignette mask
                ws.src_rgba[idx + 0] = 8;
                ws.src_rgba[idx + 1] = 8;
                ws.src_rgba[idx + 2] = 12;
                ws.src_rgba[idx + 3] = 255;
                continue;
            }

            double scale = (theta_d > 1e-8) ? (math_approx::sin_f64(theta) / (math_approx::cos_f64(theta) * theta_d)) : 1.0;
            double wx = x_d * scale;
            double wy = y_d * scale;

            // Project onto virtual world plane z = 1.0 (rectified coordinates)
            double rx = wx * lens.pfx + lens.pcx + (double)(variant * 4);
            double ry = wy * lens.pfy + lens.pcy;

            // Crisp architectural grid lines + colored scene blocks in world space
            int gx = math_approx::round_i32(rx);
            int gy = math_approx::round_i32(ry);
            int r = 48 + ((gx + 256) & 63);
            int g = 64 + ((gy + 256) & 63);
            int b = 120 + (((gx ^ gy) + 256) & 63);

            // Bright vertical architectural pillars at gx = 40 and gx = 120
            if (math_approx::abs_f64(rx - 40.0) < 2.2 || math_approx::abs_f64(rx - 120.0) < 2.2) {
                r = 240; g = 225; b = 60;
            }
            // Horizontal calibration grid bars every 24 world units
            int mod_y = ((gy % 24) + 24) % 24;
            if (mod_y <= 1) {
                r = 235; g = 90; b = 80;
            }
            // Center optical crosshair
            if (math_approx::abs_f64(rx - lens.pcx) < 2.0 && math_approx::abs_f64(ry - lens.pcy) < 12.0) {
                r = 70; g = 245; b = 140;
            }

            ws.src_rgba[idx + 0] = clamp_u8(r);
            ws.src_rgba[idx + 1] = clamp_u8(g);
            ws.src_rgba[idx + 2] = clamp_u8(b);
            ws.src_rgba[idx + 3] = 255;
        }
    }
}
