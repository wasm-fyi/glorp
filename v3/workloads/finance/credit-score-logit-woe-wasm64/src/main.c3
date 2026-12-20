module main;

import math_f64;
import woe_scorecard;

ScorecardModel g_model;
Applicant[woe_scorecard::TRAIN_N] g_train;
Applicant[woe_scorecard::EVAL_N] g_eval;

fn ulong splitmix64(ulong* state) {
    *state += 0x9e3779b97f4a7c15;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

fn double rand_unit(ulong* state) {
    ulong r = splitmix64(state);
    return (double)(r >> 11) * (1.0 / 9007199254740992.0);
}

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong quantize_f64(double x) {
    long q = (long)(x * 1000000.0 + (x >= 0.0 ? 0.5 : -0.5));
    return (ulong)q;
}

fn void generate_applicants(Applicant* out, uint n, ulong seed) {
    ulong rng = seed;
    for (uint i = 0; i < n; i++) {
        // Latent creditworthiness z in [-2.5, +2.5] (higher = riskier)
        double u1 = rand_unit(&rng) - 0.5;
        double u2 = rand_unit(&rng) - 0.5;
        double latent_risk = 2.0 * (u1 + u2);

        double age = 41.0 - 7.5 * latent_risk + 12.0 * (rand_unit(&rng) - 0.5);
        age = math_f64::clampd(age, 19.0, 74.0);

        double dti = 28.0 + 11.0 * latent_risk + 10.0 * (rand_unit(&rng) - 0.5);
        dti = math_f64::clampd(dti, 4.0, 68.0);

        double util = 42.0 + 22.0 * latent_risk + 18.0 * (rand_unit(&rng) - 0.5);
        util = math_f64::clampd(util, 1.0, 99.0);

        double delinq_score = latent_risk + 0.8 * (rand_unit(&rng) - 0.5);
        double delinq = 0.0;
        if (delinq_score > 1.8) { delinq = 3.0; }
        else if (delinq_score > 1.0) { delinq = 2.0; }
        else if (delinq_score > 0.35) { delinq = 1.0; }

        double inq_score = latent_risk + 1.0 * (rand_unit(&rng) - 0.5);
        double inq = 0.0;
        if (inq_score > 1.7) { inq = 4.0; }
        else if (inq_score > 0.9) { inq = 2.0; }
        else if (inq_score > 0.2) { inq = 1.0; }

        double hist = 78.0 - 26.0 * latent_risk + 32.0 * (rand_unit(&rng) - 0.5);
        hist = math_f64::clampd(hist, 6.0, 240.0);

        double lti = 24.0 + 12.0 * latent_risk + 14.0 * (rand_unit(&rng) - 0.5);
        lti = math_f64::clampd(lti, 3.0, 80.0);

        double emp = 5.5 - 2.4 * latent_risk + 3.0 * (rand_unit(&rng) - 0.5);
        emp = math_f64::clampd(emp, 0.2, 25.0);

        out[i].x[0] = age;
        out[i].x[1] = dti;
        out[i].x[2] = util;
        out[i].x[3] = delinq;
        out[i].x[4] = inq;
        out[i].x[5] = hist;
        out[i].x[6] = lti;
        out[i].x[7] = emp;

        uint miss = 0;
        if ((i % 37) == 0) miss |= (1u << 7);
        if ((i % 53) == 0) miss |= (1u << 5);
        out[i].missing_mask = miss;

        // True logistic default probability
        double log_odds = -1.65
            - 0.025 * (age - 40.0)
            + 0.032 * (dti - 28.0)
            + 0.018 * (util - 40.0)
            + 0.55 * delinq
            + 0.28 * inq
            - 0.008 * (hist - 72.0)
            + 0.020 * (lti - 24.0)
            - 0.085 * (emp - 5.0);
        double true_pd = math_f64::sigmoid(log_odds);
        out[i].defaulted = (rand_unit(&rng) < true_pd) ? 1u : 0u;
        out[i].ead = 4000.0 + 36000.0 * rand_unit(&rng);
        out[i].lgd = 0.35 + 0.30 * rand_unit(&rng);
    }
}

fn bool verify_scorecard_identities() {
    // 1. Check PDO / odds scaling identity: at odds=50:1 (PD = 1/51), score == 600
    double factor = 20.0 / math_f64::LN2;
    double offset = 600.0 - factor * math_f64::dln(50.0);
    double log_odds_bad_over_good = math_f64::dln(1.0 / 50.0);
    double score_at_50_to_1 = offset - factor * log_odds_bad_over_good;
    if (math_f64::dabs(score_at_50_to_1 - 600.0) > 1e-7) return false;

    // 2. Doubling odds (100:1) adds exactly 20 points (PDO)
    double score_at_100_to_1 = offset - factor * math_f64::dln(1.0 / 100.0);
    if (math_f64::dabs((score_at_100_to_1 - score_at_50_to_1) - 20.0) > 1e-7) return false;

    // 3. Monotonicity & discrimination on trained model
    Applicant prime;
    prime.x = { 48.0, 12.0, 10.0, 0.0, 0.0, 160.0, 10.0, 12.0 };
    prime.missing_mask = 0;
    prime.defaulted = 0;
    prime.ead = 20000.0;
    prime.lgd = 0.45;

    Applicant subprime;
    subprime.x = { 22.0, 52.0, 92.0, 3.0, 4.0, 14.0, 62.0, 0.5 };
    subprime.missing_mask = 0;
    subprime.defaulted = 1;
    subprime.ead = 20000.0;
    subprime.lgd = 0.45;

    int pts_prime = 0;
    int pts_sub = 0;
    double pd_prime = woe_scorecard::score_applicant(&g_model, &prime, &pts_prime);
    double pd_sub = woe_scorecard::score_applicant(&g_model, &subprime, &pts_sub);
    if (pd_prime >= pd_sub) return false;
    if (pts_prime <= pts_sub) return false;

    return true;
}

fn uint benchmark() @export("benchmark") {
    woe_scorecard::init_feature_bins(&g_model);
    generate_applicants(&g_train[0], woe_scorecard::TRAIN_N, 0x2026121801);
    generate_applicants(&g_eval[0], woe_scorecard::EVAL_N, 0x2026121802);

    uint mono_ok = woe_scorecard::fit_woe_tables(&g_model, &g_train[0], woe_scorecard::TRAIN_N);
    woe_scorecard::fit_logistic_irls(&g_model, &g_train[0], woe_scorecard::TRAIN_N);

    if (!verify_scorecard_identities()) return 0xDEAD0001;

    EvalMetrics metrics = woe_scorecard::evaluate_portfolio(&g_model, &g_eval[0], woe_scorecard::EVAL_N);
    if (metrics.auc < 0.70 || metrics.ks_stat < 0.25 || metrics.brier > 0.25) {
        return 0xDEAD0002;
    }

    ulong h = 14695981039346656037;
    h = fnv1a64_u64(h, (ulong)mono_ok);
    for (uint f = 0; f < woe_scorecard::NUM_FEATURES; f++) {
        h = fnv1a64_u64(h, quantize_f64(g_model.features[f].iv_total));
        h = fnv1a64_u64(h, quantize_f64(g_model.beta[f + 1]));
        for (uint b = 0; b < g_model.features[f].num_bins; b++) {
            h = fnv1a64_u64(h, (ulong)(long)g_model.features[f].bins[b].points);
        }
    }
    h = fnv1a64_u64(h, quantize_f64(g_model.beta[0]));
    h = fnv1a64_u64(h, quantize_f64(metrics.brier));
    h = fnv1a64_u64(h, quantize_f64(metrics.log_loss));
    h = fnv1a64_u64(h, quantize_f64(metrics.ks_stat));
    h = fnv1a64_u64(h, quantize_f64(metrics.auc));
    h = fnv1a64_u64(h, quantize_f64(metrics.expected_loss));
    h = fnv1a64_u64(h, quantize_f64(metrics.mean_pd));
    for (uint t = 0; t < 5; t++) {
        h = fnv1a64_u64(h, (ulong)metrics.tier_counts[t]);
    }

    return (uint)(h ^ (h >> 32));
}
