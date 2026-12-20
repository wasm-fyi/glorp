module main;

import geom;
import vatti_types;
import vatti_engine;
import offset;
import scenes;

vatti_types::ClipperWorkspace g_ws;

fn ulong mix64(ulong h, ulong v) @inline {
    h ^= v;
    h *= 1099511628211;
    h ^= h >> 33;
    return h;
}

fn ulong hash_result(ulong h, vatti_types::ClipperWorkspace* ws) {
    h = mix64(h, (ulong)ws.num_result_polys);
    h = mix64(h, (ulong)ws.scanbeams_processed);
    h = mix64(h, (ulong)ws.intersections_found);
    h = mix64(h, (ulong)ws.outrecs_merged);

    double total_signed_area = 0.0;
    for (int i = 0; i < ws.num_result_polys; i++) {
        vatti_types::PolySpan* sp = &ws.result_polys[i];
        total_signed_area += sp.signed_area;
        h = mix64(h, (ulong)sp.count);
        h = mix64(h, (ulong)geom::round_i64(sp.signed_area / 64.0));
        h = mix64(h, (ulong)sp.bounds.min_x);
        h = mix64(h, (ulong)sp.bounds.min_y);
        h = mix64(h, (ulong)sp.bounds.max_x);
        h = mix64(h, (ulong)sp.bounds.max_y);
        for (int k = 0; k < sp.count; k++) {
            geom::Point64 p = ws.result_pts[sp.start + k];
            h = mix64(h, (ulong)p.x);
            h = mix64(h, (ulong)p.y);
        }
    }
    h = mix64(h, (ulong)geom::round_i64(total_signed_area / 64.0));
    return h;
}

fn double sum_result_area(vatti_types::ClipperWorkspace* ws) {
    double s = 0.0;
    for (int i = 0; i < ws.num_result_polys; i++) {
        s += ws.result_polys[i].signed_area;
    }
    return s;
}

// Verify fundamental Boolean algebra & area-conservation identities before benchmarking
fn ulong self_check() {
    geom::Point64[4] sq_a;
    geom::Point64[4] sq_b;
    scenes::make_rect(&sq_a[0], 0.0, 0.0, 100.0, 100.0, false);   // Area = 10000 * SCALE^2
    scenes::make_rect(&sq_b[0], 50.0, 25.0, 150.0, 125.0, false); // Overlap = 50 * 75 = 3750 * SCALE^2

    double unit = (double)geom::SCALE * (double)geom::SCALE;

    // 1. Intersection area == 3750
    vatti_engine::clipper_reset(&g_ws);
    vatti_engine::add_path(&g_ws, &sq_a[0], 4, vatti_types::POLY_SUBJECT);
    vatti_engine::add_path(&g_ws, &sq_b[0], 4, vatti_types::POLY_CLIP);
    vatti_engine::execute(&g_ws, vatti_types::CLIP_INTERSECTION, vatti_types::FILL_NON_ZERO);
    double a_inter = sum_result_area(&g_ws) / unit;
    if (geom::abs_f64(a_inter - 3750.0) > 1.0) return 0xDEAD0001;

    // 2. Union area == 10000 + 10000 - 3750 = 16250
    vatti_engine::clipper_reset(&g_ws);
    vatti_engine::add_path(&g_ws, &sq_a[0], 4, vatti_types::POLY_SUBJECT);
    vatti_engine::add_path(&g_ws, &sq_b[0], 4, vatti_types::POLY_CLIP);
    vatti_engine::execute(&g_ws, vatti_types::CLIP_UNION, vatti_types::FILL_NON_ZERO);
    double a_union = sum_result_area(&g_ws) / unit;
    if (geom::abs_f64(a_union - 16250.0) > 1.0) return 0xDEAD0002;

    // 3. Difference (A \ B) area == 10000 - 3750 = 6250
    vatti_engine::clipper_reset(&g_ws);
    vatti_engine::add_path(&g_ws, &sq_a[0], 4, vatti_types::POLY_SUBJECT);
    vatti_engine::add_path(&g_ws, &sq_b[0], 4, vatti_types::POLY_CLIP);
    vatti_engine::execute(&g_ws, vatti_types::CLIP_DIFFERENCE, vatti_types::FILL_NON_ZERO);
    double a_diff = sum_result_area(&g_ws) / unit;
    if (geom::abs_f64(a_diff - 6250.0) > 1.0) return 0xDEAD0003;

    // 4. XOR area == 16250 - 3750 = 12500
    vatti_engine::clipper_reset(&g_ws);
    vatti_engine::add_path(&g_ws, &sq_a[0], 4, vatti_types::POLY_SUBJECT);
    vatti_engine::add_path(&g_ws, &sq_b[0], 4, vatti_types::POLY_CLIP);
    vatti_engine::execute(&g_ws, vatti_types::CLIP_XOR, vatti_types::FILL_NON_ZERO);
    double a_xor = sum_result_area(&g_ws) / unit;
    if (geom::abs_f64(a_xor - 12500.0) > 1.0) return 0xDEAD0004;

    // 5. Hole test: [0,100]^2 minus [25,75]^2 == 7500 (outer +10000, hole -2500)
    geom::Point64[4] inner_sq;
    scenes::make_rect(&inner_sq[0], 25.0, 25.0, 75.0, 75.0, false);
    vatti_engine::clipper_reset(&g_ws);
    vatti_engine::add_path(&g_ws, &sq_a[0], 4, vatti_types::POLY_SUBJECT);
    vatti_engine::add_path(&g_ws, &inner_sq[0], 4, vatti_types::POLY_CLIP);
    vatti_engine::execute(&g_ws, vatti_types::CLIP_DIFFERENCE, vatti_types::FILL_NON_ZERO);
    double a_ring = sum_result_area(&g_ws) / unit;
    if (g_ws.num_result_polys != 2 || geom::abs_f64(a_ring - 7500.0) > 1.0) return 0xDEAD0005;

    return 0;
}

fn ulong benchmark() @export("benchmark") {
    ulong err = self_check();
    if (err != 0) return err;

    ulong h = 14695981039346656037;

    geom::Point64[256] poly_a;
    geom::Point64[256] poly_b;
    geom::Point64[256] poly_c;
    geom::Point64[256] poly_d;

    // Scene 1: 14-tooth involute gear clipped against rotated 9-pointed star across ALL 4 ClipTypes
    int n_gear = scenes::make_gear(&poly_a[0], 14, 0.0, 0.0, 68.0, 96.0, 0.12);
    int n_hole = scenes::make_ngon(&poly_c[0], 16, 0.0, 0.0, 28.0, 0.0, true); // CW central bore hole
    int n_star = scenes::make_star(&poly_b[0], 9, 14.0, -8.0, 102.0, 42.0, 0.37);

    for (int op = 0; op < 4; op++) {
        vatti_engine::clipper_reset(&g_ws);
        vatti_engine::add_path(&g_ws, &poly_a[0], n_gear, vatti_types::POLY_SUBJECT);
        vatti_engine::add_path(&g_ws, &poly_c[0], n_hole, vatti_types::POLY_SUBJECT);
        vatti_engine::add_path(&g_ws, &poly_b[0], n_star, vatti_types::POLY_CLIP);
        vatti_engine::execute(&g_ws, op, vatti_types::FILL_NON_ZERO);
        h = hash_result(h, &g_ws);
    }

    // Scene 2: Complex self-intersecting Lissajous curve evaluated under ALL 4 FillRules
    //          (NON_ZERO, EVEN_ODD, POSITIVE, NEGATIVE) + clipped against octagonal frame!
    int n_liss = scenes::make_lissajous(&poly_a[0], 48, 0.0, 0.0, 95.0, 88.0, 3, 4);
    int n_oct = scenes::make_ngon(&poly_b[0], 8, 8.0, 6.0, 74.0, 0.25, false);
    for (int fr = 0; fr < 4; fr++) {
        vatti_engine::clipper_reset(&g_ws);
        vatti_engine::add_path(&g_ws, &poly_a[0], n_liss, vatti_types::POLY_SUBJECT);
        vatti_engine::add_path(&g_ws, &poly_b[0], n_oct, vatti_types::POLY_CLIP);
        vatti_engine::execute(&g_ws, vatti_types::CLIP_INTERSECTION, fr);
        h = hash_result(h, &g_ws);

        vatti_engine::clipper_reset(&g_ws);
        vatti_engine::add_path(&g_ws, &poly_a[0], n_liss, vatti_types::POLY_SUBJECT);
        vatti_engine::execute(&g_ws, vatti_types::CLIP_UNION, fr);
        h = hash_result(h, &g_ws);
    }

    // Scene 3: PCB / VLSI multi-bar rectilinear comb mask clipped against 3 rotated diagonal traces
    int n_comb = scenes::make_comb(&poly_a[0], -80.0, -70.0, 160.0, 140.0, 6);
    geom::Point64[4] base_trace;
    scenes::make_rect(&base_trace[0], -110.0, -14.0, 110.0, 14.0, false);

    for (int op = 0; op < 4; op++) {
        vatti_engine::clipper_reset(&g_ws);
        vatti_engine::add_path(&g_ws, &poly_a[0], n_comb, vatti_types::POLY_SUBJECT);
        for (int t = 0; t < 3; t++) {
            double ang = 0.45 + (double)t * 0.55;
            double c = geom::cos_f64(ang);
            double s = geom::sin_f64(ang);
            double ty = ((double)t - 1.0) * 34.0 * (double)geom::SCALE;
            geom::transform_points_simd(&poly_d[0], &base_trace[0], 4, c, -s, s, c, 0.0, ty);
            vatti_engine::add_path(&g_ws, &poly_d[0], 4, vatti_types::POLY_CLIP);
        }
        vatti_engine::execute(&g_ws, op, vatti_types::FILL_EVEN_ODD);
        h = hash_result(h, &g_ws);
    }

    // Scene 4: Concentric Swiss-cheese plate (1 outer + 4 CW holes) vs 7-pointed star
    int n_plate = scenes::make_ngon(&poly_a[0], 24, 0.0, 0.0, 100.0, 0.0, false);
    int n_s7 = scenes::make_star(&poly_b[0], 7, -6.0, 10.0, 92.0, 38.0, 0.19);
    for (int op = 0; op < 4; op++) {
        vatti_engine::clipper_reset(&g_ws);
        vatti_engine::add_path(&g_ws, &poly_a[0], n_plate, vatti_types::POLY_SUBJECT);
        for (int hi = 0; hi < 4; hi++) {
            double ha = (double)hi * geom::HALF_PI + 0.4;
            int nh = scenes::make_ngon(&poly_c[0], 10, 48.0 * geom::cos_f64(ha), 48.0 * geom::sin_f64(ha), 18.0, 0.0, true);
            vatti_engine::add_path(&g_ws, &poly_c[0], nh, vatti_types::POLY_SUBJECT);
        }
        vatti_engine::add_path(&g_ws, &poly_b[0], n_s7, vatti_types::POLY_CLIP);
        vatti_engine::execute(&g_ws, op, vatti_types::FILL_NON_ZERO);
        h = hash_result(h, &g_ws);
    }

    // Scene 5: Mitered, Rounded, and Beveled Path Offsetting (both inflation & inset)
    int n_off_star = scenes::make_star(&poly_a[0], 6, 0.0, 0.0, 80.0, 34.0, 0.2);
    int n_off_comb = scenes::make_comb(&poly_b[0], -60.0, -50.0, 120.0, 100.0, 4);

    double[2] deltas = { 12.0 * (double)geom::SCALE, -6.0 * (double)geom::SCALE };
    for (int di = 0; di < 2; di++) {
        for (int jt = 0; jt < 3; jt++) {
            offset::offset_polygon(&g_ws, &poly_a[0], n_off_star, deltas[di], jt, 2.5, 1.5 * (double)geom::SCALE);
            h = hash_result(h, &g_ws);

            offset::offset_polygon(&g_ws, &poly_b[0], n_off_comb, deltas[di], jt, 2.0, 1.5 * (double)geom::SCALE);
            h = hash_result(h, &g_ws);
        }
    }

    return h;
}
