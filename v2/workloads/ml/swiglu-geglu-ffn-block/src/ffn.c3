module ffn;
import mlmath;

const int SEQ_LEN = 24;
const int D_MODEL = 128;
const int D_FF = 384;
const int NUM_LAYERS = 4;

alias Float4 = float[<4>];

struct FfnWeights
{
    float[D_MODEL] rms_weight;
    float[D_FF * D_MODEL] w_gate;
    float[D_FF * D_MODEL] w_up;
    float[D_MODEL * D_FF] w_down;
    bool use_geglu;
}

struct FfnScratch
{
    float[SEQ_LEN * D_MODEL] hidden;
    float[SEQ_LEN * D_MODEL] normed;
    float[SEQ_LEN * D_FF] gated;
}

fn float splitmix_f32(ulong* state, float scale) @inline
{
    *state += 0x9E3779B97F4A7C15;
    ulong z = *state;
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EB;
    z = z ^ (z >> 31);
    float u = (float)((uint)(z >> 40)) / 16777216.0f;
    return (u * 2.0f - 1.0f) * scale;
}

fn void init_layer(FfnWeights* layer, ulong* rng, bool use_geglu)
{
    layer.use_geglu = use_geglu;
    float s_in = 1.0f / mlmath::sqrt_f32((float)D_MODEL);
    float s_ff = 1.0f / mlmath::sqrt_f32((float)D_FF);

    for (int i = 0; i < D_MODEL; i++)
    {
        layer.rms_weight[i] = 1.0f + 0.08f * splitmix_f32(rng, 1.0f);
    }
    for (int i = 0; i < D_FF * D_MODEL; i++)
    {
        layer.w_gate[i] = splitmix_f32(rng, s_in);
        layer.w_up[i] = splitmix_f32(rng, s_in);
    }
    for (int i = 0; i < D_MODEL * D_FF; i++)
    {
        layer.w_down[i] = splitmix_f32(rng, s_ff);
    }
}

fn void rmsnorm_block(FfnScratch* sc, FfnWeights* w)
{
    float inv_d = 1.0f / (float)D_MODEL;
    for (int t = 0; t < SEQ_LEN; t++)
    {
        int base = t * D_MODEL;
        Float4 vacc = { 0.0f, 0.0f, 0.0f, 0.0f };
        for (int i = 0; i < D_MODEL; i += 4)
        {
            Float4 vx = *(Float4*)&sc.hidden[base + i];
            vacc += vx * vx;
        }
        float mean_sq = (vacc[0] + vacc[1] + vacc[2] + vacc[3]) * inv_d;
        float inv_rms = 1.0f / mlmath::sqrt_f32(mean_sq + 1e-5f);
        Float4 vinv = { inv_rms, inv_rms, inv_rms, inv_rms };

        for (int i = 0; i < D_MODEL; i += 4)
        {
            Float4 vx = *(Float4*)&sc.hidden[base + i];
            Float4 vw = *(Float4*)&w.rms_weight[i];
            *(Float4*)&sc.normed[base + i] = vx * vinv * vw;
        }
    }
}

fn void forward_ffn_layer(FfnScratch* sc, FfnWeights* w)
{
    // 1. Pre-FFN RMSNorm
    rmsnorm_block(sc, w);

    // 2. Dual Gate & Up projections + SwiGLU or GeGLU elementwise gating
    for (int t = 0; t < SEQ_LEN; t++)
    {
        float* x_row = &sc.normed[t * D_MODEL];
        float* g_row = &sc.gated[t * D_FF];

        for (int j = 0; j < D_FF; j++)
        {
            float* wg_row = &w.w_gate[j * D_MODEL];
            float* wu_row = &w.w_up[j * D_MODEL];

            Float4 acc_g = { 0.0f, 0.0f, 0.0f, 0.0f };
            Float4 acc_u = { 0.0f, 0.0f, 0.0f, 0.0f };
            for (int k = 0; k < D_MODEL; k += 4)
            {
                Float4 vx = *(Float4*)&x_row[k];
                Float4 vg = *(Float4*)&wg_row[k];
                Float4 vu = *(Float4*)&wu_row[k];
                acc_g += vx * vg;
                acc_u += vx * vu;
            }
            float gate_val = acc_g[0] + acc_g[1] + acc_g[2] + acc_g[3];
            float up_val   = acc_u[0] + acc_u[1] + acc_u[2] + acc_u[3];

            float act = w.use_geglu ? mlmath::gelu_tanh_f32(gate_val) : mlmath::silu_f32(gate_val);
            g_row[j] = act * up_val;
        }
    }

    // 3. Down projection + Residual addition
    for (int t = 0; t < SEQ_LEN; t++)
    {
        float* g_row = &sc.gated[t * D_FF];
        float* h_row = &sc.hidden[t * D_MODEL];

        for (int i = 0; i < D_MODEL; i++)
        {
            float* wd_row = &w.w_down[i * D_FF];
            Float4 acc = { 0.0f, 0.0f, 0.0f, 0.0f };
            for (int k = 0; k < D_FF; k += 4)
            {
                Float4 vg = *(Float4*)&g_row[k];
                Float4 vd = *(Float4*)&wd_row[k];
                acc += vg * vd;
            }
            h_row[i] += acc[0] + acc[1] + acc[2] + acc[3];
        }
    }
}
