module scorer;
import fraud_types;
import geo_mcc;
import velocity;

// Evaluate 4 transactions simultaneously in SIMD128 float[<4>] lanes
// and return quantized risk points [0..1000] in int[<4>].
fn Int4 score_batch_4(FraudEngine* eng, AuthEvent* evs)
{
    Float4 r1m;
    Float4 r1h;
    Float4 r24h;
    Float4 rgeo;
    Float4 rmcc;
    Float4 rz;

    for (int lane = 0; lane < 4; lane++)
    {
        AuthEvent* ev = &evs[lane];
        CardProfile* c = &eng.cards[ev.card_id];
        VelocitySummary vs = velocity::eval_and_update_velocity(eng, ev);
        MccProfile mp = geo_mcc::get_mcc_profile(ev.mcc);

        float burst_1m = (vs.spend_1m / c.limit_1m) + 0.25f * (float)(vs.cnt_1m - 1);
        float burst_1h = (vs.spend_1h / c.limit_1h) + 0.14f * (float)(vs.cnt_1h - 1) + 0.18f * (float)vs.same_mcc_1h;
        float burst_24h = (vs.spend_24h / c.limit_24h);
        float geo_ratio = vs.geo_kmh / 900.0f;
        if (ev.country != c.home_country) geo_ratio += 0.35f;

        float mcc_score = mp.base_risk * (ev.is_cnp != 0 ? mp.cnp_mult : 1.0f);
        if (ev.is_night != 0) mcc_score += 0.12f;

        float z = (ev.amount - c.mean_amt) / c.std_amt;
        if (z < 0.0f) z = 0.0f;

        r1m[lane]  = burst_1m * mp.vel_sensitivity;
        r1h[lane]  = burst_1h * mp.vel_sensitivity;
        r24h[lane] = burst_24h;
        rgeo[lane] = geo_ratio;
        rmcc[lane] = mcc_score;
        rz[lane]   = z * 0.28f;
    }

    // Clamp each rule channel in SIMD128 to [0.0, 2.5]
    Float4 zero = { 0.0f, 0.0f, 0.0f, 0.0f };
    Float4 cap  = { 2.5f, 2.5f, 2.5f, 2.5f };

    r1m  = clamp_f4(r1m, zero, cap);
    r1h  = clamp_f4(r1h, zero, cap);
    r24h = clamp_f4(r24h, zero, cap);
    rgeo = clamp_f4(rgeo, zero, cap);
    rmcc = clamp_f4(rmcc, zero, cap);
    rz   = clamp_f4(rz, zero, cap);

    // Weighted linear combination in SIMD128
    Float4 w1m  = { 210.0f, 210.0f, 210.0f, 210.0f };
    Float4 w1h  = { 155.0f, 155.0f, 155.0f, 155.0f };
    Float4 w24h = {  95.0f,  95.0f,  95.0f,  95.0f };
    Float4 wgeo = { 245.0f, 245.0f, 245.0f, 245.0f };
    Float4 wmcc = { 185.0f, 185.0f, 185.0f, 185.0f };
    Float4 wz   = { 110.0f, 110.0f, 110.0f, 110.0f };

    Float4 raw_pts = r1m * w1m + r1h * w1h + r24h * w24h + rgeo * wgeo + rmcc * wmcc + rz * wz;
    Float4 max_pts = { 1000.0f, 1000.0f, 1000.0f, 1000.0f };
    Float4 clamped = clamp_f4(raw_pts, zero, max_pts);

    // Saturating float->int conversion in SIMD128
    Int4 pts = (Int4)clamped;

    for (int lane = 0; lane < 4; lane++)
    {
        int p = pts[lane];
        int dec = 0;
        if (p >= 760) { dec = 3; }      // HARD_DECLINE
        else if (p >= 560) { dec = 2; } // SOFT_DECLINE
        else if (p >= 360) { dec = 1; } // CHALLENGE_3DS
        eng.decision_counts[dec]++;
    }
    return pts;
}

fn Float4 clamp_f4(Float4 v, Float4 lo, Float4 hi) @inline
{
    Float4 t = $$select($$veccomplt(v, lo), lo, v);
    return $$select($$veccompgt(t, hi), hi, t);
}
