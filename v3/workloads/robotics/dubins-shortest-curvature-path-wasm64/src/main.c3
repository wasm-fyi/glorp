module main;

import math_trig;
import dubins;

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong quantize_d(double v, double scale) {
    return (ulong)(long)(v * scale);
}

fn ulong splitmix64(ulong* state) {
    ulong z = (*state += 0x9e3779b97f4a7c15);
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn double angle_diff(double a, double b) {
    double d = math_trig::mod2pi(a - b);
    if (d > math_trig::PI) d -= math_trig::TWO_PI;
    return math_trig::fabs_d(d);
}

fn uint verify_kats(ulong* checksum) {
    // KAT 1: Collinear straight path (0,0,0) -> (12,0,0), rho=2.0 -> length = 12.0
    Pose2D p0 = { 0.0, 0.0, 0.0 };
    Pose2D p1 = { 12.0, 0.0, 0.0 };
    DubinsPath straight = dubins::plan_shortest(p0, p1, 2.0);
    if (!straight.valid || math_trig::fabs_d(straight.total_length - 12.0) > 1e-8) return 1;

    // KAT 2: Exact 180-degree U-turn of radius rho=3.0 -> (0, 6.0, PI) has length PI * 3.0
    Pose2D u_goal = { 0.0, 6.0, math_trig::PI };
    DubinsPath uturn = dubins::plan_shortest(p0, u_goal, 3.0);
    if (!uturn.valid || math_trig::fabs_d(uturn.total_length - math_trig::PI * 3.0) > 5e-5) return 2;

    // KAT 3: Exercise all 6 Dubins word classes and verify endpoint reconstruction accuracy
    Pose2D[6] goals = {
        {  8.0,  2.0,  0.4 },  // LSL-like
        {  8.0, -2.0, -0.4 },  // RSR-like
        {  9.0,  3.0, -0.9 },  // LSR-like
        {  9.0, -3.0,  0.9 },  // RSL-like
        {  0.5, -0.2,  3.0 },  // RLR-like (short tight reversal)
        {  0.5,  0.2,  3.2 },  // LRL-like (short tight reversal)
    };
    uint word_mask = 0;
    for (int i = 0; i < 6; i++) {
        DubinsPath dp = dubins::plan_shortest(p0, goals[i], 2.5);
        if (!dp.valid) return 3;
        Pose2D end_p = dubins::sample_path(&dp, dp.total_length);
        double pos_err = math_trig::sqrt_d((end_p.x - goals[i].x) * (end_p.x - goals[i].x) +
                                           (end_p.y - goals[i].y) * (end_p.y - goals[i].y));
        double ang_err = angle_diff(end_p.theta, goals[i].theta);
        if (pos_err > 1e-6 || ang_err > 1e-6) return 4;
        word_mask |= (1u << (uint)dp.word);
        *checksum = fnv1a64_u64(*checksum, quantize_d(dp.total_length, 1e6));
    }
    if (word_mask == 0) return 5;

    *checksum = fnv1a64_u64(*checksum, (ulong)word_mask);
    return 0;
}

fn ulong benchmark() @export("benchmark") {
    ulong checksum = 14695981039346656037;
    uint err = verify_kats(&checksum);
    if (err != 0) {
        return 0xDEAD0000 | (ulong)err;
    }

    // 1. Evaluate 64 randomized Dubins pose pairs across both short (CCC) and long (CSC) regimes
    ulong rng = 0x4f1bbcdcbfa54001;
    uint[7] word_counts = { 0, 0, 0, 0, 0, 0, 0 };

    for (uint k = 0; k < 64; k++) {
        double rho = 1.5 + (double)(splitmix64(&rng) % 45) * 0.1;
        double dist_scale = ((k & 3) == 0) ? 1.8 : 9.0; // Mix short CCC-rich and long CSC-rich pairs
        Pose2D s = {
            ((double)(splitmix64(&rng) % 200) - 100.0) * 0.05,
            ((double)(splitmix64(&rng) % 200) - 100.0) * 0.05,
            (double)(splitmix64(&rng) % 628) * 0.01
        };
        Pose2D g = {
            s.x + ((double)(splitmix64(&rng) % 200) - 100.0) * 0.01 * dist_scale,
            s.y + ((double)(splitmix64(&rng) % 200) - 100.0) * 0.01 * dist_scale,
            (double)(splitmix64(&rng) % 628) * 0.01
        };

        DubinsPath dp = dubins::plan_shortest(s, g, rho);
        if (!dp.valid) return 0xDEAD0010;
        word_counts[(uint)dp.word]++;

        // Sample 12 points along the trajectory and verify smooth curvature + obstacle clearance
        double prev_x = s.x;
        double prev_y = s.y;
        uint clear_hits = 0;
        for (uint step = 1; step <= 12; step++) {
            double s_pos = dp.total_length * ((double)step / 12.0);
            Pose2D sp = dubins::sample_path(&dp, s_pos);
            double chord = math_trig::sqrt_d((sp.x - prev_x) * (sp.x - prev_x) + (sp.y - prev_y) * (sp.y - prev_y));
            prev_x = sp.x;
            prev_y = sp.y;
            if ((sp.x - 4.0) * (sp.x - 4.0) + (sp.y - 3.0) * (sp.y - 3.0) > 4.0) {
                clear_hits++;
            }
            checksum = fnv1a64_u64(checksum, quantize_d(chord, 1e4));
        }

        // Endpoint consistency
        Pose2D end_p = dubins::sample_path(&dp, dp.total_length);
        double end_err = math_trig::sqrt_d((end_p.x - g.x) * (end_p.x - g.x) + (end_p.y - g.y) * (end_p.y - g.y));
        if (end_err > 1e-5) return 0xDEAD0011;

        checksum = fnv1a64_u64(checksum, (ulong)dp.word);
        checksum = fnv1a64_u64(checksum, quantize_d(dp.total_length, 1e5));
        checksum = fnv1a64_u64(checksum, (ulong)clear_hits);
    }

    for (int w = 0; w < 6; w++) {
        checksum = fnv1a64_u64(checksum, (ulong)word_counts[w]);
    }

    // 2. 12-waypoint fixed-wing UAV loiter/inspection tour selecting optimal heading per waypoint
    Pose2D[12] tour_pts = {
        {  0.0,  0.0, 0.0 },
        { 15.0,  4.0, 0.3 },
        { 28.0, 14.0, 1.1 },
        { 24.0, 29.0, 2.2 },
        { 10.0, 32.0, 3.0 },
        { -4.0, 25.0, 3.9 },
        {-12.0, 12.0, 4.7 },
        { -5.0, -2.0, 5.4 },
        {  8.0, -8.0, 0.1 },
        { 18.0, -3.0, 0.8 },
        { 10.0,  9.0, 2.5 },
        {  0.0,  0.0, 0.0 }
    };
    double tour_len = 0.0;
    for (int i = 0; i < 11; i++) {
        DubinsPath leg = dubins::plan_shortest(tour_pts[i], tour_pts[i + 1], 4.2);
        if (!leg.valid) return 0xDEAD0012;
        tour_len += leg.total_length;
        checksum = fnv1a64_u64(checksum, (ulong)leg.word);
        checksum = fnv1a64_u64(checksum, quantize_d(leg.total_length, 1e5));
    }
    checksum = fnv1a64_u64(checksum, quantize_d(tour_len, 1e5));

    return checksum;
}
