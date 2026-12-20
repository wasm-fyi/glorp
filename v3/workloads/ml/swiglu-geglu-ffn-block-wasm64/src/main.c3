module main;
import ffn;
import mlmath;

// Static BSS buffers (reset deterministically inside benchmark() for 100% idempotency)
FfnWeights g_layer;
FfnScratch g_scratch;

fn ulong fnv1a64(ulong h, ulong v) @inline
{
    h ^= v;
    return h * 1099511628211;
}

fn ulong hash_quantized_hidden(ulong h)
{
    int total = ffn::SEQ_LEN * ffn::D_MODEL;
    for (int i = 0; i < total; i += 4)
    {
        Float4 vx = *(Float4*)&g_scratch.hidden[i];
        Float4 scaled = vx * (Float4){ 4096.0f, 4096.0f, 4096.0f, 4096.0f };
        for (int lane = 0; lane < 4; lane++)
        {
            float val = scaled[lane];
            if (val > 1000000.0f) val = 1000000.0f;
            if (val < -1000000.0f) val = -1000000.0f;
            int q = (int)val;
            h = fnv1a64(h, (uint)q);
        }
    }
    return h;
}

fn ulong benchmark() @export("benchmark")
{
    ulong rng = 0x5357_4947_4C55_2026;

    // Synthesize initial hidden state [SEQ_LEN x D_MODEL]
    for (int t = 0; t < ffn::SEQ_LEN; t++)
    {
        for (int d = 0; d < ffn::D_MODEL; d++)
        {
            g_scratch.hidden[t * ffn::D_MODEL + d] = ffn::splitmix_f32(&rng, 0.85f);
        }
    }

    ulong h = 14695981039346656037;

    // Execute 4 alternating SwiGLU and GeGLU transformer FFN layers
    for (int layer_idx = 0; layer_idx < ffn::NUM_LAYERS; layer_idx++)
    {
        bool use_geglu = (layer_idx & 1) != 0;
        ffn::init_layer(&g_layer, &rng, use_geglu);
        ffn::forward_ffn_layer(&g_scratch, &g_layer);
        h = hash_quantized_hidden(h);
    }

    return h;
}
