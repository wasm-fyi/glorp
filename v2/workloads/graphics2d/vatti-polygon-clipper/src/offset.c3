module offset;

import geom;
import vatti_types;
import vatti_engine;

// Compute unit outward normal for edge p0 -> p1 (assuming CCW outer polygon: outward is right-hand normal (dy, -dx)/len)
fn geom::Vec2d edge_outward_normal(geom::Point64 p0, geom::Point64 p1) @inline {
    double dx = (double)(p1.x - p0.x);
    double dy = (double)(p1.y - p0.y);
    double len = geom::sqrt_f64(dx * dx + dy * dy);
    if (len < 1e-9) {
        geom::Vec2d z = { 0.0, 0.0 };
        return z;
    }
    geom::Vec2d n = { dy / len, -dx / len };
    return n;
}

// Build raw offset contour with MITER, ROUND, or BEVEL joins, then resolve self-intersections
// through the Vatti scanbeam clipper!
fn void offset_polygon(
    vatti_types::ClipperWorkspace* ws,
    geom::Point64* pts,
    int count,
    double delta,
    int join_type,
    double miter_limit,
    double arc_tolerance
) {
    if (count < 3) return;

    int out_n = 0;

    // Precompute outward unit normals for all edges (using workspace linear-memory scratch)
    int n = count < 512 ? count : 512;
    for (int i = 0; i < n; i++) {
        int j = (i + 1 == n) ? 0 : i + 1;
        ws.offset_norms[i] = edge_outward_normal(pts[i], pts[j]);
    }

    double abs_delta = geom::abs_f64(delta);
    double steps_per_rad = 0.0;
    if (join_type == vatti_types::JOIN_ROUND && abs_delta > 1.0) {
        double tol = arc_tolerance > 1.0 ? arc_tolerance : 1.0;
        double ratio = 1.0 - tol / abs_delta;
        if (ratio < 0.0) ratio = 0.0;
        if (ratio > 0.9999) ratio = 0.9999;
        // acos(ratio) approx via atan2(sqrt(1 - r^2), r)
        double step_angle = 2.0 * geom::atan2_f64(geom::sqrt_f64(1.0 - ratio * ratio), ratio);
        if (step_angle < 0.08) step_angle = 0.08;
        steps_per_rad = 1.0 / step_angle;
    }

    for (int i = 0; i < n; i++) {
        int prev_e = (i == 0) ? n - 1 : i - 1;
        int curr_e = i;
        geom::Vec2d n1 = ws.offset_norms[prev_e];
        geom::Vec2d n2 = ws.offset_norms[curr_e];
        geom::Point64 pt = pts[i];

        double sin_a = n1.x * n2.y - n1.y * n2.x; // cross(n1, n2)
        double cos_a = n1.x * n2.x + n1.y * n2.y; // dot(n1, n2)

        // Check if corner is concave relative to offset sign (sin_a * delta < 0 => reflex/inner turn)
        bool is_concave = (sin_a * delta) < -1e-6;

        if (is_concave) {
            if (out_n + 3 <= 2048) {
                ws.offset_raw[out_n].x = pt.x + geom::round_i64(n1.x * delta);
                ws.offset_raw[out_n].y = pt.y + geom::round_i64(n1.y * delta);
                out_n++;
                ws.offset_raw[out_n] = pt;
                out_n++;
                ws.offset_raw[out_n].x = pt.x + geom::round_i64(n2.x * delta);
                ws.offset_raw[out_n].y = pt.y + geom::round_i64(n2.y * delta);
                out_n++;
            }
        } else if (join_type == vatti_types::JOIN_MITER) {
            double denom = 1.0 + cos_a;
            double miter_sq = denom > 1e-9 ? (2.0 / denom) : 1e9;
            if (miter_sq <= miter_limit * miter_limit && denom > 1e-6) {
                double q = delta / denom;
                if (out_n < 2048) {
                    ws.offset_raw[out_n].x = pt.x + geom::round_i64((n1.x + n2.x) * q);
                    ws.offset_raw[out_n].y = pt.y + geom::round_i64((n1.y + n2.y) * q);
                    out_n++;
                }
            } else {
                if (out_n + 2 <= 2048) {
                    ws.offset_raw[out_n].x = pt.x + geom::round_i64(n1.x * delta);
                    ws.offset_raw[out_n].y = pt.y + geom::round_i64(n1.y * delta);
                    out_n++;
                    ws.offset_raw[out_n].x = pt.x + geom::round_i64(n2.x * delta);
                    ws.offset_raw[out_n].y = pt.y + geom::round_i64(n2.y * delta);
                    out_n++;
                }
            }
        } else if (join_type == vatti_types::JOIN_ROUND) {
            double angle = geom::atan2_f64(sin_a, cos_a);
            double abs_ang = geom::abs_f64(angle);
            int steps = (int)(abs_ang * steps_per_rad) + 1;
            if (steps < 2) steps = 2;
            if (steps > 16) steps = 16;

            double step_a = angle / (double)steps;
            double step_cos = geom::cos_f64(step_a);
            double step_sin = geom::sin_f64(step_a);

            double vx = n1.x * delta;
            double vy = n1.y * delta;
            for (int s = 0; s <= steps; s++) {
                if (out_n < 2048) {
                    ws.offset_raw[out_n].x = pt.x + geom::round_i64(vx);
                    ws.offset_raw[out_n].y = pt.y + geom::round_i64(vy);
                    out_n++;
                }
                double nx = vx * step_cos - vy * step_sin;
                double ny = vx * step_sin + vy * step_cos;
                vx = nx;
                vy = ny;
            }
        } else {
            if (out_n + 2 <= 2048) {
                ws.offset_raw[out_n].x = pt.x + geom::round_i64(n1.x * delta);
                ws.offset_raw[out_n].y = pt.y + geom::round_i64(n1.y * delta);
                out_n++;
                ws.offset_raw[out_n].x = pt.x + geom::round_i64(n2.x * delta);
                ws.offset_raw[out_n].y = pt.y + geom::round_i64(n2.y * delta);
                out_n++;
            }
        }
    }

    // Feed raw self-intersecting offset polygon into Vatti Union to resolve all loops cleanly
    vatti_engine::clipper_reset(ws);
    vatti_engine::add_path(ws, &ws.offset_raw[0], out_n, vatti_types::POLY_SUBJECT);
    int fill = (delta >= 0.0) ? vatti_types::FILL_POSITIVE : vatti_types::FILL_POSITIVE;
    vatti_engine::execute(ws, vatti_types::CLIP_UNION, fill);
}
