module woe_scorecard;

import math_f64;

const uint NUM_FEATURES = 8;
const uint MAX_BINS = 6;
const uint NUM_PARAMS = 9; // intercept + 8 WoE features
const uint TRAIN_N = 1024;
const uint EVAL_N = 2048;

struct WoeBin {
    double upper; // inclusive upper threshold (last bin uses +1e18)
    uint good_cnt;
    uint bad_cnt;
    double woe;
    double iv_contrib;
    int points;
}

struct FeatureSpec {
    uint num_bins;
    int monotonic_dir; // +1 if higher bin => higher WoE (lower risk), -1 if higher bin => lower WoE
    double iv_total;
    double missing_woe;
    WoeBin[MAX_BINS] bins;
}

struct Applicant {
    double[NUM_FEATURES] x;
    uint missing_mask;
    uint defaulted; // 1 = bad, 0 = good
    double ead;     // exposure at default ($)
    double lgd;     // loss given default [0..1]
}

struct ScorecardModel {
    FeatureSpec[NUM_FEATURES] features;
    double[NUM_PARAMS] beta;
    double pdo;
    double target_score;
    double target_odds;
    double factor;
    double offset;
}

struct EvalMetrics {
    double brier;
    double log_loss;
    double ks_stat;
    double auc;
    double expected_loss;
    double mean_pd;
    uint[5] tier_counts; // prime+, prime, near-prime, subprime, high-risk
    uint monotonic_ok;
}

fn uint lookup_bin(FeatureSpec* f, double val, bool is_missing) {
    if (is_missing) return f.num_bins; // sentinel for missing
    for (uint b = 0; b + 1 < f.num_bins; b++) {
        if (val <= f.bins[b].upper) return b;
    }
    return f.num_bins - 1;
}

fn double feature_woe(FeatureSpec* f, double val, bool is_missing) {
    uint b = lookup_bin(f, val, is_missing);
    if (b >= f.num_bins) return f.missing_woe;
    return f.bins[b].woe;
}

fn void init_feature_bins(ScorecardModel* m) {
    // 0: Age (years) - higher age => lower risk (+1 WoE trend)
    m.features[0].num_bins = 5;
    m.features[0].monotonic_dir = 1;
    m.features[0].bins[0].upper = 25.0;
    m.features[0].bins[1].upper = 32.0;
    m.features[0].bins[2].upper = 42.0;
    m.features[0].bins[3].upper = 54.0;
    m.features[0].bins[4].upper = 1e18;

    // 1: DTI (%) - higher DTI => higher risk (-1 WoE trend)
    m.features[1].num_bins = 5;
    m.features[1].monotonic_dir = -1;
    m.features[1].bins[0].upper = 15.0;
    m.features[1].bins[1].upper = 25.0;
    m.features[1].bins[2].upper = 35.0;
    m.features[1].bins[3].upper = 45.0;
    m.features[1].bins[4].upper = 1e18;

    // 2: Credit Utilization (%) - higher util => higher risk (-1 WoE trend)
    m.features[2].num_bins = 5;
    m.features[2].monotonic_dir = -1;
    m.features[2].bins[0].upper = 15.0;
    m.features[2].bins[1].upper = 35.0;
    m.features[2].bins[2].upper = 60.0;
    m.features[2].bins[3].upper = 85.0;
    m.features[2].bins[4].upper = 1e18;

    // 3: Delinquencies 2yr - more delinq => higher risk (-1 WoE trend)
    m.features[3].num_bins = 4;
    m.features[3].monotonic_dir = -1;
    m.features[3].bins[0].upper = 0.0;
    m.features[3].bins[1].upper = 1.0;
    m.features[3].bins[2].upper = 2.0;
    m.features[3].bins[3].upper = 1e18;

    // 4: Inquiries 6m - more inquiries => higher risk (-1 WoE trend)
    m.features[4].num_bins = 4;
    m.features[4].monotonic_dir = -1;
    m.features[4].bins[0].upper = 0.0;
    m.features[4].bins[1].upper = 1.0;
    m.features[4].bins[2].upper = 3.0;
    m.features[4].bins[3].upper = 1e18;

    // 5: Bureau History (months) - longer history => lower risk (+1 WoE trend)
    m.features[5].num_bins = 5;
    m.features[5].monotonic_dir = 1;
    m.features[5].bins[0].upper = 24.0;
    m.features[5].bins[1].upper = 48.0;
    m.features[5].bins[2].upper = 84.0;
    m.features[5].bins[3].upper = 144.0;
    m.features[5].bins[4].upper = 1e18;

    // 6: Loan-to-Income (%) - higher LTI => higher risk (-1 WoE trend)
    m.features[6].num_bins = 4;
    m.features[6].monotonic_dir = -1;
    m.features[6].bins[0].upper = 15.0;
    m.features[6].bins[1].upper = 30.0;
    m.features[6].bins[2].upper = 50.0;
    m.features[6].bins[3].upper = 1e18;

    // 7: Employment Tenure (years) - longer tenure => lower risk (+1 WoE trend)
    m.features[7].num_bins = 4;
    m.features[7].monotonic_dir = 1;
    m.features[7].bins[0].upper = 1.5;
    m.features[7].bins[1].upper = 4.0;
    m.features[7].bins[2].upper = 9.0;
    m.features[7].bins[3].upper = 1e18;

    // Standard consumer credit scorecard scaling: 600 points at 50:1 good:bad odds, 20 PDO
    m.pdo = 20.0;
    m.target_score = 600.0;
    m.target_odds = 50.0;
    m.factor = m.pdo / math_f64::LN2;
    // score = offset - factor * log_odds(bad/good)
    // At odds(good:bad) = 50:1, log_odds(bad/good) = ln(1/50) = -ln(50)
    // 600 = offset - factor * (-ln(50)) => offset = 600 - factor * ln(50)
    m.offset = m.target_score - m.factor * math_f64::dln(m.target_odds);
}

fn uint fit_woe_tables(ScorecardModel* m, Applicant* data, uint n) {
    uint total_good = 0;
    uint total_bad = 0;
    for (uint f = 0; f < NUM_FEATURES; f++) {
        for (uint b = 0; b < m.features[f].num_bins; b++) {
            m.features[f].bins[b].good_cnt = 0;
            m.features[f].bins[b].bad_cnt = 0;
        }
    }
    for (uint i = 0; i < n; i++) {
        if (data[i].defaulted != 0) {
            total_bad++;
        } else {
            total_good++;
        }
        for (uint f = 0; f < NUM_FEATURES; f++) {
            bool is_miss = ((data[i].missing_mask >> f) & 1) != 0;
            uint b = lookup_bin(&m.features[f], data[i].x[f], is_miss);
            if (b < m.features[f].num_bins) {
                if (data[i].defaulted != 0) {
                    m.features[f].bins[b].bad_cnt++;
                } else {
                    m.features[f].bins[b].good_cnt++;
                }
            }
        }
    }

    uint mono_ok = 1;
    double tg = (double)total_good + 0.5 * (double)MAX_BINS;
    double tb = (double)total_bad + 0.5 * (double)MAX_BINS;

    for (uint f = 0; f < NUM_FEATURES; f++) {
        double iv_sum = 0.0;
        double min_w = 1e9;
        double max_w = -1e9;
        for (uint b = 0; b < m.features[f].num_bins; b++) {
            double pg = ((double)m.features[f].bins[b].good_cnt + 0.5) / tg;
            double pb = ((double)m.features[f].bins[b].bad_cnt + 0.5) / tb;
            double woe = math_f64::dln(pg / pb);
            double iv = (pg - pb) * woe;
            m.features[f].bins[b].woe = woe;
            m.features[f].bins[b].iv_contrib = iv;
            iv_sum += iv;
            if (woe < min_w) min_w = woe;
            if (woe > max_w) max_w = woe;
            if (b > 0) {
                double prev = m.features[f].bins[b - 1].woe;
                if (m.features[f].monotonic_dir > 0 && woe + 1e-9 < prev) mono_ok = 0;
                if (m.features[f].monotonic_dir < 0 && woe - 1e-9 > prev) mono_ok = 0;
            }
        }
        m.features[f].iv_total = iv_sum;
        // Conservative neutral/slightly adverse WoE for missing values
        m.features[f].missing_woe = 0.5 * min_w;
    }
    return mono_ok;
}

fn bool solve_linear_system(double[NUM_PARAMS][NUM_PARAMS]* a, double[NUM_PARAMS]* b, double[NUM_PARAMS]* x) {
    for (uint col = 0; col < NUM_PARAMS; col++) {
        uint piv = col;
        double best = math_f64::dabs((*a)[col][col]);
        for (uint r = col + 1; r < NUM_PARAMS; r++) {
            double v = math_f64::dabs((*a)[r][col]);
            if (v > best) {
                best = v;
                piv = r;
            }
        }
        if (best < 1e-12) return false;
        if (piv != col) {
            for (uint c = col; c < NUM_PARAMS; c++) {
                double tmp = (*a)[col][c];
                (*a)[col][c] = (*a)[piv][c];
                (*a)[piv][c] = tmp;
            }
            double tb = (*b)[col];
            (*b)[col] = (*b)[piv];
            (*b)[piv] = tb;
        }
        double diag = (*a)[col][col];
        for (uint r = col + 1; r < NUM_PARAMS; r++) {
            double factor = (*a)[r][col] / diag;
            if (factor == 0.0) continue;
            for (uint c = col; c < NUM_PARAMS; c++) {
                (*a)[r][c] -= factor * (*a)[col][c];
            }
            (*b)[r] -= factor * (*b)[col];
        }
    }
    for (int r = (int)NUM_PARAMS - 1; r >= 0; r--) {
        double sum = (*b)[(uint)r];
        for (uint c = (uint)r + 1; c < NUM_PARAMS; c++) {
            sum -= (*a)[(uint)r][c] * (*x)[c];
        }
        (*x)[(uint)r] = sum / (*a)[(uint)r][(uint)r];
    }
    return true;
}

fn void fit_logistic_irls(ScorecardModel* m, Applicant* data, uint n) {
    uint bad_cnt = 0;
    for (uint i = 0; i < n; i++) {
        if (data[i].defaulted != 0) bad_cnt++;
    }
    double p_prior = math_f64::clampd((double)bad_cnt / (double)n, 0.01, 0.99);
    m.beta[0] = math_f64::dln(p_prior / (1.0 - p_prior));
    for (uint f = 1; f < NUM_PARAMS; f++) {
        // Since higher WoE means higher good/bad ratio, negative beta increases bad log-odds when WoE drops
        m.beta[f] = -0.5;
    }

    double[NUM_PARAMS][NUM_PARAMS] hess;
    double[NUM_PARAMS] grad;
    double[NUM_PARAMS] step;
    double[NUM_PARAMS] row_x;

    for (uint iter = 0; iter < 6; iter++) {
        for (uint r = 0; r < NUM_PARAMS; r++) {
            grad[r] = 0.0;
            step[r] = 0.0;
            for (uint c = 0; c < NUM_PARAMS; c++) {
                hess[r][c] = (r == c) ? 1e-3 : 0.0; // L2 ridge for stability
            }
        }
        // Ridge penalty gradient
        for (uint r = 1; r < NUM_PARAMS; r++) {
            grad[r] -= 1e-3 * m.beta[r];
        }

        for (uint i = 0; i < n; i++) {
            row_x[0] = 1.0;
            double z = m.beta[0];
            for (uint f = 0; f < NUM_FEATURES; f++) {
                bool is_miss = ((data[i].missing_mask >> f) & 1) != 0;
                double w = feature_woe(&m.features[f], data[i].x[f], is_miss);
                row_x[f + 1] = w;
                z += m.beta[f + 1] * w;
            }
            double p = math_f64::sigmoid(z);
            double wt = p * (1.0 - p);
            if (wt < 1e-9) wt = 1e-9;
            double err = (double)data[i].defaulted - p;

            for (uint r = 0; r < NUM_PARAMS; r++) {
                double xr = row_x[r];
                grad[r] += xr * err;
                for (uint c = r; c < NUM_PARAMS; c++) {
                    hess[r][c] += wt * xr * row_x[c];
                }
            }
        }
        for (uint r = 0; r < NUM_PARAMS; r++) {
            for (uint c = 0; c < r; c++) {
                hess[r][c] = hess[c][r];
            }
        }
        if (!solve_linear_system(&hess, &grad, &step)) break;
        for (uint r = 0; r < NUM_PARAMS; r++) {
            m.beta[r] += step[r];
        }
    }

    // Scale scorecard points per bin:
    // total_score = (offset - factor * beta_0) - factor * sum(beta_{f+1} * woe)
    double per_feat_base = (m.offset - m.factor * m.beta[0]) / (double)NUM_FEATURES;
    for (uint f = 0; f < NUM_FEATURES; f++) {
        double bf = m.beta[f + 1];
        for (uint b = 0; b < m.features[f].num_bins; b++) {
            double pts = per_feat_base - m.factor * bf * m.features[f].bins[b].woe;
            m.features[f].bins[b].points = (int)(pts >= 0.0 ? pts + 0.5 : pts - 0.5);
        }
    }
}

fn double score_applicant(ScorecardModel* m, Applicant* app, int* out_points) {
    double log_odds = m.beta[0];
    int total_pts = 0;
    for (uint f = 0; f < NUM_FEATURES; f++) {
        bool is_miss = ((app.missing_mask >> f) & 1) != 0;
        uint b = lookup_bin(&m.features[f], app.x[f], is_miss);
        double w = (b < m.features[f].num_bins) ? m.features[f].bins[b].woe : m.features[f].missing_woe;
        log_odds += m.beta[f + 1] * w;
        if (b < m.features[f].num_bins) {
            total_pts += m.features[f].bins[b].points;
        } else {
            double per_feat_base = (m.offset - m.factor * m.beta[0]) / (double)NUM_FEATURES;
            double pts = per_feat_base - m.factor * m.beta[f + 1] * w;
            total_pts += (int)(pts >= 0.0 ? pts + 0.5 : pts - 0.5);
        }
    }
    *out_points = total_pts;
    return math_f64::sigmoid(log_odds);
}

fn EvalMetrics evaluate_portfolio(ScorecardModel* m, Applicant* data, uint n) {
    EvalMetrics res;
    res.brier = 0.0;
    res.log_loss = 0.0;
    res.ks_stat = 0.0;
    res.auc = 0.0;
    res.expected_loss = 0.0;
    res.mean_pd = 0.0;
    res.monotonic_ok = 1;
    for (uint t = 0; t < 5; t++) res.tier_counts[t] = 0;

    // 100-bucket histogram over PD [0, 1] for exact O(N) KS and ROC-AUC
    const uint H_BINS = 100;
    uint[100] good_hist;
    uint[100] bad_hist;
    for (uint k = 0; k < H_BINS; k++) {
        good_hist[k] = 0;
        bad_hist[k] = 0;
    }

    uint total_good = 0;
    uint total_bad = 0;
    for (uint i = 0; i < n; i++) {
        int pts = 0;
        double pd = score_applicant(m, &data[i], &pts);
        double y = (double)data[i].defaulted;
        double diff = pd - y;
        res.brier += diff * diff;
        double p_clip = math_f64::clampd(pd, 1e-9, 1.0 - 1e-9);
        res.log_loss -= (y * math_f64::dln(p_clip) + (1.0 - y) * math_f64::dln(1.0 - p_clip));
        res.mean_pd += pd;
        res.expected_loss += pd * data[i].lgd * data[i].ead;

        if (pts >= 720) { res.tier_counts[0]++; }
        else if (pts >= 660) { res.tier_counts[1]++; }
        else if (pts >= 600) { res.tier_counts[2]++; }
        else if (pts >= 540) { res.tier_counts[3]++; }
        else { res.tier_counts[4]++; }

        uint h = (uint)(pd * 99.999);
        if (h >= H_BINS) h = H_BINS - 1;
        if (data[i].defaulted != 0) {
            bad_hist[h]++;
            total_bad++;
        } else {
            good_hist[h]++;
            total_good++;
        }
    }

    res.brier /= (double)n;
    res.log_loss /= (double)n;
    res.mean_pd /= (double)n;

    if (total_good > 0 && total_bad > 0) {
        double cum_good = 0.0;
        double cum_bad = 0.0;
        double prev_fpr = 0.0;
        double prev_tpr = 0.0;
        double auc_sum = 0.0;
        double max_ks = 0.0;
        // Sweep from highest PD bucket down to 0 (ROC curve)
        for (int k = (int)H_BINS - 1; k >= 0; k--) {
            cum_bad += (double)bad_hist[(uint)k];
            cum_good += (double)good_hist[(uint)k];
            double tpr = cum_bad / (double)total_bad;
            double fpr = cum_good / (double)total_good;
            auc_sum += 0.5 * (fpr - prev_fpr) * (tpr + prev_tpr);
            double ks = math_f64::dabs(tpr - fpr);
            if (ks > max_ks) max_ks = ks;
            prev_fpr = fpr;
            prev_tpr = tpr;
        }
        res.ks_stat = max_ks;
        res.auc = auc_sum;
    }
    return res;
}
