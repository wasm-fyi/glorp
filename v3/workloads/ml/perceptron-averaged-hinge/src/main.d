module main;

import types;
import online_learner;

private __gshared LearnerWorkspace g_ws;

private ulong fnvMix64(ulong h, ulong v) {
    h ^= v;
    return h * 1099511628211UL;
}

private ulong splitmix64(ref ulong state) {
    state += 0x9E3779B97F4A7C15UL;
    ulong z = state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL;
    return z ^ (z >> 31);
}

private void synthStream(float* x, uint* y, size_t n, ulong seed) {
    ulong rng = seed;
    for (size_t i = 0; i < n; i++) {
        uint cls = cast(uint)(i % NUM_CLASSES);
        y[i] = cls;
        float* row = &x[i * FEAT_DIM];
        // Dense harmonic signature + sparse hashed active feature buckets per class
        for (size_t d = 0; d < 24; d++) {
            float u = cast(float)(splitmix64(rng) & 0xFFFFUL) / 65535.0f - 0.5f;
            float sig = 0.65f * rt_sinf(0.47f * cast(float)(cls + 1) + 0.31f * cast(float)(d + 1));
            row[d] = sig + 0.30f * u;
        }
        for (size_t d = 24; d < FEAT_DIM; d++) {
            row[d] = 0.0f;
        }
        // Activate 6 sparse hashed indicator slots per sample
        for (size_t s = 0; s < 6; s++) {
            ulong h = splitmix64(rng);
            size_t slot = 24 + ((cast(size_t)(cls * 7 + s * 13 + (h & 3UL))) % (FEAT_DIM - 24));
            row[slot] += 0.85f;
        }
    }
}

extern (C) export ulong benchmark() {
    memset(&g_ws, 0, LearnerWorkspace.sizeof);
    pa_mm_reset();

    synthStream(g_ws.train_x.ptr, g_ws.train_y.ptr, N_TRAIN, 0x5041_325F_5452_4149UL);
    synthStream(g_ws.test_x.ptr, g_ws.test_y.ptr, N_TEST, 0x5041_325F_5445_5354UL);

    ulong digest = 14695981039346656037UL;
    ulong total_steps = 0;
    enum ulong W_BYTES = cast(ulong)(NUM_CLASSES * FEAT_DIM * float.sizeof);

    for (size_t e = 0; e < EPOCHS; e++) {
        float ep_loss = 0.0f;
        uint ep_upds = 0;
        trainPaEpoch(&g_ws, e, 1.25f, total_steps, ep_loss, ep_upds);
        finalizePolyakRuppertAvg(&g_ws, total_steps);

        // Archive averaged weights snapshot for this epoch in secondary memory ($archive_mem)
        pa_mm_store_weights(cast(ulong)e, g_ws.w_avg.ptr, W_BYTES);

        EvalMetrics m_primal = evaluateLinearModel(g_ws.w_primal.ptr, g_ws.test_x.ptr, g_ws.test_y.ptr, N_TEST);
        EvalMetrics m_avg = evaluateLinearModel(g_ws.w_avg.ptr, g_ws.test_x.ptr, g_ws.test_y.ptr, N_TEST);

        digest = fnvMix64(digest, cast(ulong)ep_upds);
        digest = fnvMix64(digest, cast(ulong)rt_llroundf(ep_loss * 10000.0f));
        digest = fnvMix64(digest, cast(ulong)m_primal.correct);
        digest = fnvMix64(digest, cast(ulong)m_avg.correct);
        digest = fnvMix64(digest, cast(ulong)rt_llroundf(m_avg.mean_margin * 10000.0f));
        digest = fnvMix64(digest, cast(ulong)rt_llroundf(m_avg.mean_hinge * 10000.0f));
    }

    // Reload epoch-0 snapshot from secondary memory and compare against final averaged weights
    pa_mm_load_weights(0UL, g_ws.w_snapshot.ptr, W_BYTES);
    EvalMetrics m_snap0 = evaluateLinearModel(g_ws.w_snapshot.ptr, g_ws.test_x.ptr, g_ws.test_y.ptr, N_TEST);
    digest = fnvMix64(digest, cast(ulong)m_snap0.correct);

    enum size_t W_LEN = NUM_CLASSES * FEAT_DIM;
    for (size_t i = 0; i < W_LEN; i++) {
        g_ws.q_weights[i] = cast(int)rt_llroundf(g_ws.w_avg[i] * 1000.0f);
    }
    digest = fnvMix64(digest, rt_xxh64(g_ws.q_weights.ptr, W_LEN * int.sizeof, 0x7711UL));

    return digest;
}
