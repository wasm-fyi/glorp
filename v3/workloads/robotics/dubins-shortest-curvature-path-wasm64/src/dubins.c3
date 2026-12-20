module dubins;

import math_trig;

enum DubinsWord : int {
    LSL,
    RSR,
    LSR,
    RSL,
    RLR,
    LRL,
    INVALID
}

enum SegType : int {
    LEFT,
    STRAIGHT,
    RIGHT
}

struct Pose2D {
    double x;
    double y;
    double theta;
}

struct DubinsPath {
    Pose2D start;
    double rho;
    double[3] seg_len; // Normalized segment lengths (in units of rho)
    DubinsWord word;
    double total_length; // Physical length (sum * rho)
    bool valid;
}

fn SegType[3] word_segments(DubinsWord w) {
    switch (w) {
        case LSL: return { SegType.LEFT, SegType.STRAIGHT, SegType.LEFT };
        case RSR: return { SegType.RIGHT, SegType.STRAIGHT, SegType.RIGHT };
        case LSR: return { SegType.LEFT, SegType.STRAIGHT, SegType.RIGHT };
        case RSL: return { SegType.RIGHT, SegType.STRAIGHT, SegType.LEFT };
        case RLR: return { SegType.RIGHT, SegType.LEFT, SegType.RIGHT };
        case LRL: return { SegType.LEFT, SegType.RIGHT, SegType.LEFT };
        default:  return { SegType.STRAIGHT, SegType.STRAIGHT, SegType.STRAIGHT };
    }
}

fn bool eval_word(
    DubinsWord w,
    double d,
    double alpha,
    double beta,
    double* out_t,
    double* out_p,
    double* out_q
) {
    double sa = math_trig::sin_d(alpha);
    double sb = math_trig::sin_d(beta);
    double ca = math_trig::cos_d(alpha);
    double cb = math_trig::cos_d(beta);
    double c_ab = math_trig::cos_d(alpha - beta);

    switch (w) {
        case LSL:
            double tmp0 = d + sa - sb;
            double p2 = 2.0 + d * d - 2.0 * c_ab + 2.0 * d * (sa - sb);
            if (p2 < -1e-11) return false;
            if (p2 < 0.0) p2 = 0.0;
            double tmp1 = math_trig::atan2_d(cb - ca, tmp0);
            *out_t = math_trig::mod2pi(-alpha + tmp1);
            *out_p = math_trig::sqrt_d(p2);
            *out_q = math_trig::mod2pi(beta - tmp1);
            return true;

        case RSR:
            double tmp0_r = d - sa + sb;
            double p2_r = 2.0 + d * d - 2.0 * c_ab + 2.0 * d * (sb - sa);
            if (p2_r < -1e-11) return false;
            if (p2_r < 0.0) p2_r = 0.0;
            double tmp1_r = math_trig::atan2_d(ca - cb, tmp0_r);
            *out_t = math_trig::mod2pi(alpha - tmp1_r);
            *out_p = math_trig::sqrt_d(p2_r);
            *out_q = math_trig::mod2pi(-beta + tmp1_r);
            return true;

        case LSR:
            double p2_lsr = -2.0 + d * d + 2.0 * c_ab + 2.0 * d * (sa + sb);
            if (p2_lsr < -1e-11) return false;
            if (p2_lsr < 0.0) p2_lsr = 0.0;
            double p_lsr = math_trig::sqrt_d(p2_lsr);
            double tmp2 = math_trig::atan2_d(-ca - cb, d + sa + sb) - math_trig::atan2_d(-2.0, p_lsr);
            *out_t = math_trig::mod2pi(-alpha + tmp2);
            *out_p = p_lsr;
            *out_q = math_trig::mod2pi(-math_trig::mod2pi(beta) + tmp2);
            return true;

        case RSL:
            double p2_rsl = d * d - 2.0 + 2.0 * c_ab - 2.0 * d * (sa + sb);
            if (p2_rsl < -1e-11) return false;
            if (p2_rsl < 0.0) p2_rsl = 0.0;
            double p_rsl = math_trig::sqrt_d(p2_rsl);
            double tmp2_r = math_trig::atan2_d(ca + cb, d - sa - sb) - math_trig::atan2_d(2.0, p_rsl);
            *out_t = math_trig::mod2pi(alpha - tmp2_r);
            *out_p = p_rsl;
            *out_q = math_trig::mod2pi(beta - tmp2_r);
            return true;

        case RLR:
            double tmp_rlr = (6.0 - d * d + 2.0 * c_ab + 2.0 * d * (sa - sb)) / 8.0;
            if (math_trig::fabs_d(tmp_rlr) > 1.0 + 1e-11) return false;
            if (tmp_rlr > 1.0) tmp_rlr = 1.0;
            if (tmp_rlr < -1.0) tmp_rlr = -1.0;
            double p_rlr = math_trig::mod2pi(math_trig::TWO_PI - math_trig::acos_d(tmp_rlr));
            double phi_rlr = math_trig::atan2_d(ca - cb, d - sa + sb);
            double t_rlr = math_trig::mod2pi(alpha - phi_rlr + math_trig::mod2pi(p_rlr * 0.5));
            *out_t = t_rlr;
            *out_p = p_rlr;
            *out_q = math_trig::mod2pi(alpha - beta - t_rlr + math_trig::mod2pi(p_rlr));
            return true;

        case LRL:
            double tmp_lrl = (6.0 - d * d + 2.0 * c_ab + 2.0 * d * (sb - sa)) / 8.0;
            if (math_trig::fabs_d(tmp_lrl) > 1.0 + 1e-11) return false;
            if (tmp_lrl > 1.0) tmp_lrl = 1.0;
            if (tmp_lrl < -1.0) tmp_lrl = -1.0;
            double p_lrl = math_trig::mod2pi(math_trig::TWO_PI - math_trig::acos_d(tmp_lrl));
            double phi_lrl = math_trig::atan2_d(ca - cb, d + sa - sb);
            double t_lrl = math_trig::mod2pi(-alpha - phi_lrl + p_lrl * 0.5);
            *out_t = t_lrl;
            *out_p = p_lrl;
            *out_q = math_trig::mod2pi(math_trig::mod2pi(beta) - alpha - t_lrl + math_trig::mod2pi(p_lrl));
            return true;

        default:
            return false;
    }
}

fn DubinsPath plan_shortest(Pose2D start, Pose2D goal, double rho) {
    DubinsPath best;
    best.start = start;
    best.rho = rho;
    best.word = DubinsWord.INVALID;
    best.total_length = 1.0e30;
    best.valid = false;

    double dx = goal.x - start.x;
    double dy = goal.y - start.y;
    double d_phys = math_trig::sqrt_d(dx * dx + dy * dy);
    double d = d_phys / rho;

    double th = (d_phys > 1e-12) ? math_trig::mod2pi(math_trig::atan2_d(dy, dx)) : 0.0;
    double alpha = math_trig::mod2pi(start.theta - th);
    double beta = math_trig::mod2pi(goal.theta - th);

    double best_norm_len = 1.0e30;

    for (int w_idx = 0; w_idx < 6; w_idx++) {
        DubinsWord w = (DubinsWord)w_idx;
        double t, p, q;
        if (eval_word(w, d, alpha, beta, &t, &p, &q)) {
            double cost = t + p + q;
            if (cost < best_norm_len) {
                best_norm_len = cost;
                best.word = w;
                best.seg_len[0] = t;
                best.seg_len[1] = p;
                best.seg_len[2] = q;
                best.total_length = cost * rho;
                best.valid = true;
            }
        }
    }
    return best;
}

fn Pose2D advance_segment(Pose2D p, SegType kind, double len_norm, double rho) {
    double st = math_trig::sin_d(p.theta);
    double ct = math_trig::cos_d(p.theta);
    Pose2D out;
    switch (kind) {
        case LEFT:
            out.theta = p.theta + len_norm;
            out.x = p.x + rho * (math_trig::sin_d(out.theta) - st);
            out.y = p.y - rho * (math_trig::cos_d(out.theta) - ct);
            break;
        case RIGHT:
            out.theta = p.theta - len_norm;
            out.x = p.x - rho * (math_trig::sin_d(out.theta) - st);
            out.y = p.y + rho * (math_trig::cos_d(out.theta) - ct);
            break;
        case STRAIGHT:
            out.theta = p.theta;
            out.x = p.x + len_norm * rho * ct;
            out.y = p.y + len_norm * rho * st;
            break;
    }
    out.theta = math_trig::mod2pi(out.theta);
    return out;
}

fn Pose2D sample_path(DubinsPath* path, double s_phys) {
    if (!path.valid) return path.start;
    double rem = s_phys / path.rho;
    if (rem < 0.0) rem = 0.0;
    double total_norm = path.seg_len[0] + path.seg_len[1] + path.seg_len[2];
    if (rem > total_norm) rem = total_norm;

    SegType[3] segs = word_segments(path.word);
    Pose2D cur = path.start;

    for (int i = 0; i < 3; i++) {
        double l = path.seg_len[i];
        if (rem <= l) {
            return advance_segment(cur, segs[i], rem, path.rho);
        }
        cur = advance_segment(cur, segs[i], l, path.rho);
        rem -= l;
    }
    return cur;
}
