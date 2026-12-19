module lidar_sim;
import math3d;

struct Point3
{
    double x;
    double y;
    double z;
}

struct Pose6
{
    double tx;
    double ty;
    double tz;
    double rx;
    double ry;
    double rz;
}

fn double rng_unit(ulong* state) @inline
{
    *state = math3d::mix64(*state);
    return (double)((*state) >> 11) * (1.0 / 9007199254740992.0);
}

fn double rng_sym(ulong* state) @inline
{
    return rng_unit(state) * 2.0 - 1.0;
}

/// Build 3x3 XYZ Euler rotation matrix R = Rz(rz) * Ry(ry) * Rx(rx).
fn void euler_to_mat3(double rx, double ry, double rz, double* r_out)
{
    double sin_x, cos_x, sin_y, cos_y, sin_z, cos_z;
    math3d::sincos_d(rx, &sin_x, &cos_x);
    math3d::sincos_d(ry, &sin_y, &cos_y);
    math3d::sincos_d(rz, &sin_z, &cos_z);

    r_out[0] = cos_z * cos_y;
    r_out[1] = cos_z * sin_y * sin_x - sin_z * cos_x;
    r_out[2] = cos_z * sin_y * cos_x + sin_z * sin_x;

    r_out[3] = sin_z * cos_y;
    r_out[4] = sin_z * sin_y * sin_x + cos_z * cos_x;
    r_out[5] = sin_z * sin_y * cos_x - cos_z * sin_x;

    r_out[6] = -sin_y;
    r_out[7] = cos_y * sin_x;
    r_out[8] = cos_y * cos_x;
}

/// Sample a deterministic 3D point on the urban autonomous-driving corridor scene:
/// - Asphalt road + curbs (z = 0..0.22)
/// - Left & right building facades with architectural recessed columns (y = +-7.5m)
/// - Parked vehicles along curbs
/// - Roadside cylindrical light poles
/// - Overhead highway sign gantry (breaks X translation ambiguity!)
fn Point3 sample_urban_scene(int idx, int total, ulong* rng, double noise_sigma)
{
    Point3 pt;
    int bucket = idx % 10;

    if (bucket < 3)
    {
        // Road surface + raised curbs: x in [-10, 10], y in [-6.5, 6.5], z ~ 0
        pt.x = -10.0 + 20.0 * rng_unit(rng);
        pt.y = -6.5 + 13.0 * rng_unit(rng);
        pt.z = (math3d::fabs_d(pt.y) > 5.0) ? 0.22 : 0.0;
    }
    else if (bucket < 5)
    {
        // Left & right building facades (y = +-7.5m, z in [0.2, 5.4])
        double side = ((idx & 1) == 0) ? -7.5 : 7.5;
        pt.x = -10.0 + 20.0 * rng_unit(rng);
        // Architectural pilaster indentations along X for strong longitudinal gradient
        int bay = math3d::floor_i((pt.x + 10.0) * 0.4);
        double recess = ((bay & 1) == 0) ? 0.0 : 0.45;
        pt.y = (side < 0.0) ? (side - recess) : (side + recess);
        pt.z = 0.2 + 5.2 * rng_unit(rng);
    }
    else if (bucket < 7)
    {
        // Cross-street building facade & overhead gantry at x = +-9.5m and x = 3.2m
        if ((idx & 1) == 0)
        {
            pt.x = ((idx & 2) == 0) ? 9.6 : -9.6;
            pt.y = -7.2 + 14.4 * rng_unit(rng);
            pt.z = 0.2 + 4.8 * rng_unit(rng);
        }
        else
        {
            // Overhead sign gantry at x = 3.2m
            pt.x = 3.2 + 0.35 * rng_sym(rng);
            pt.y = -5.5 + 11.0 * rng_unit(rng);
            pt.z = 3.6 + 1.1 * rng_unit(rng);
        }
    }
    else if (bucket < 9)
    {
        // 4 Parked vehicles (box hulls providing rich 3D corners for all 6 DoF)
        int car = idx & 3;
        double cx = (car == 0) ? -4.8 : ((car == 1) ? 1.6 : ((car == 2) ? -2.2 : 5.4));
        double cy = ((car & 1) == 0) ? -3.8 : 3.8;
        int face = (int)(rng_unit(rng) * 5.0);
        if (face == 0)
        {
            pt.x = cx + 2.1 * rng_sym(rng);
            pt.y = cy + 0.9 * rng_sym(rng);
            pt.z = 1.48;
        }
        else if (face == 1 || face == 2)
        {
            pt.x = cx + 2.1 * rng_sym(rng);
            pt.y = cy + ((face == 1) ? 0.9 : -0.9);
            pt.z = 0.25 + 1.23 * rng_unit(rng);
        }
        else
        {
            pt.x = cx + ((face == 3) ? 2.1 : -2.1);
            pt.y = cy + 0.9 * rng_sym(rng);
            pt.z = 0.25 + 1.23 * rng_unit(rng);
        }
    }
    else
    {
        // Roadside cylindrical light poles at 6 fixed positions
        int pole = idx % 6;
        double px = -7.5 + (double)(pole % 3) * 7.5;
        double py = (pole < 3) ? -5.4 : 5.4;
        double ang = rng_unit(rng) * 2.0 * math3d::PI;
        double sa, ca;
        math3d::sincos_d(ang, &sa, &ca);
        pt.x = px + 0.22 * ca;
        pt.y = py + 0.22 * sa;
        pt.z = 0.2 + 4.8 * rng_unit(rng);
    }

    // Add deterministic Gaussian-like sensor noise (Irwin-Hall 3-uniform sum)
    double nx = (rng_sym(rng) + rng_sym(rng) + rng_sym(rng)) * (noise_sigma * 0.57735);
    double ny = (rng_sym(rng) + rng_sym(rng) + rng_sym(rng)) * (noise_sigma * 0.57735);
    double nz = (rng_sym(rng) + rng_sym(rng) + rng_sym(rng)) * (noise_sigma * 0.57735);
    pt.x += nx;
    pt.y += ny;
    pt.z += nz;
    return pt;
}

/// Generate a perturbed live LiDAR scan by sampling the urban scene and applying
/// the inverse of `true_pose` so that registering `scan` against the map recovers `true_pose`.
fn void generate_target_scan(Point3* scan_out, int count, Pose6 true_pose, ulong seed)
{
    ulong rng = seed;
    double[9] rot;
    euler_to_mat3(true_pose.rx, true_pose.ry, true_pose.rz, &rot[0]);

    for (int i = 0; i < count; i++)
    {
        Point3 w = sample_urban_scene(i, count, &rng, 0.025);
        // Inject 4% dynamic outlier points (e.g. moving pedestrians / birds) to test NDT robustness
        if ((i % 25) == 19)
        {
            w.x += 2.2 * rng_sym(&rng);
            w.y += 2.2 * rng_sym(&rng);
            w.z += 1.2 * rng_unit(&rng);
        }
        // Local sensor point x = R^T * (w - t) so that R * x + t == w
        double dx = w.x - true_pose.tx;
        double dy = w.y - true_pose.ty;
        double dz = w.z - true_pose.tz;
        scan_out[i].x = rot[0] * dx + rot[3] * dy + rot[6] * dz;
        scan_out[i].y = rot[1] * dx + rot[4] * dy + rot[7] * dz;
        scan_out[i].z = rot[2] * dx + rot[5] * dy + rot[8] * dz;
    }
}
