module stft_ola;
import fft;
import math_det;

const usz FRAME_N = fft::FFT_N; // 512
const usz HOP_H = FRAME_N / 4;  // 128 (75% overlap)
const usz RING_CAP = 1024;
const usz RING_MASK = RING_CAP - 1;

struct StftPipeline
{
    fft::FftTables tbl;
    float[FRAME_N] hann;
    float[FRAME_N] hann_sq;
    float[RING_CAP] in_ring;
    float[RING_CAP] out_ola;
    float[RING_CAP] out_norm;
    float[FRAME_N] frame_re;
    float[FRAME_N] frame_im;
    float[FRAME_N / 2 + 1] prev_mag;
    usz in_write;
    usz in_read;
    usz out_write;
    usz out_read;
    usz buffered_in;
    usz frames_processed;
    double spectral_energy_acc;
}

fn void init(StftPipeline* st)
{
    fft::init_tables(&st.tbl);
    for (usz i = 0; i < FRAME_N; i++)
    {
        float w = 0.5f * (1.0f - (float)math_det::cos_d(math_det::TWO_PI_D * (double)i / (double)FRAME_N));
        st.hann[i] = w;
        st.hann_sq[i] = w * w;
    }
    for (usz i = 0; i < RING_CAP; i++)
    {
        st.in_ring[i] = 0.0f;
        st.out_ola[i] = 0.0f;
        st.out_norm[i] = 0.0f;
    }
    for (usz i = 0; i < FRAME_N; i++)
    {
        st.frame_re[i] = 0.0f;
        st.frame_im[i] = 0.0f;
    }
    for (usz i = 0; i <= FRAME_N / 2; i++)
    {
        st.prev_mag[i] = 0.0f;
    }
    st.in_write = 0;
    st.in_read = 0;
    st.out_write = 0;
    st.out_read = 0;
    st.buffered_in = 0;
    st.frames_processed = 0;
    st.spectral_energy_acc = 0.0;
}

/// Process one hop of FRAME_N samples from the circular input ring,
/// apply STFT -> optional phase-coherent spectral manipulation -> IFFT -> 75%-overlap Hann OLA.
fn void process_frame(StftPipeline* st, bool shape_spectrum)
{
    // 1. Gather circular input frame * analysis Hann window using SIMD128
    for (usz i = 0; i < FRAME_N; i += 4)
    {
        usz idx0 = (st.in_read + i) & RING_MASK;
        usz idx1 = (st.in_read + i + 1) & RING_MASK;
        usz idx2 = (st.in_read + i + 2) & RING_MASK;
        usz idx3 = (st.in_read + i + 3) & RING_MASK;

        float[<4>] x = { st.in_ring[idx0], st.in_ring[idx1], st.in_ring[idx2], st.in_ring[idx3] };
        float[<4>] w = { st.hann[i], st.hann[i + 1], st.hann[i + 2], st.hann[i + 3] };
        float[<4>] wx = x * w;
        for (usz lane = 0; lane < 4; lane++)
        {
            st.frame_re[i + lane] = wx[lane];
            st.frame_im[i + lane] = 0.0f;
        }
    }

    // 2. Forward FFT
    fft::complex_fft(&st.tbl, &st.frame_re[0], &st.frame_im[0], false);

    // 3. Phase-coherent spectral processing on bins [0 .. N/2] preserving conjugate symmetry
    double frame_energy = 0.0;
    if (shape_spectrum)
    {
        for (usz k = 0; k <= FRAME_N / 2; k++)
        {
            float re = st.frame_re[k];
            float im = st.frame_im[k];
            float mag = math_det::sqrt_f(re * re + im * im);
            frame_energy += (double)(re * re + im * im);

            // Smooth temporal spectral envelope + gentle HF presence shelf + soft-knee gate
            float sm_mag = 0.35f * st.prev_mag[k] + 0.65f * mag;
            st.prev_mag[k] = sm_mag;

            // Frequency-dependent tilt: slight low-cut below bin 4, presence boost around bins 24..96
            float bin_f = (float)k;
            float shelf = 1.0f;
            if (k < 4)
            {
                shelf = 0.25f * (bin_f + 1.0f);
            }
            else if (k >= 16 && k <= 128)
            {
                shelf = 1.18f;
            }
            else if (k > 128)
            {
                shelf = 0.90f;
            }

            // Soft-knee spectral gate (preserves phase: scales re & im identically!)
            const float KNEE = 0.15f;
            float gate = sm_mag > KNEE ? 1.0f : (sm_mag / (KNEE + 1e-6f));
            float gain = shelf * (0.2f + 0.8f * gate * gate);

            float out_re = re * gain;
            float out_im = im * gain;
            st.frame_re[k] = out_re;
            st.frame_im[k] = out_im;
            if (k > 0 && k < FRAME_N / 2)
            {
                st.frame_re[FRAME_N - k] = out_re;
                st.frame_im[FRAME_N - k] = -out_im;
            }
        }
    }
    else
    {
        for (usz k = 0; k <= FRAME_N / 2; k++)
        {
            float re = st.frame_re[k];
            float im = st.frame_im[k];
            frame_energy += (double)(re * re + im * im);
        }
    }
    st.spectral_energy_acc += frame_energy;

    // 4. Inverse FFT
    fft::complex_fft(&st.tbl, &st.frame_re[0], &st.frame_im[0], true);

    // 5. Synthesis Hann window + 75%-overlap accumulation into circular OLA ring via SIMD128
    for (usz i = 0; i < FRAME_N; i += 4)
    {
        usz idx0 = (st.out_write + i) & RING_MASK;
        usz idx1 = (st.out_write + i + 1) & RING_MASK;
        usz idx2 = (st.out_write + i + 2) & RING_MASK;
        usz idx3 = (st.out_write + i + 3) & RING_MASK;

        float[<4>] y = { st.frame_re[i], st.frame_re[i + 1], st.frame_re[i + 2], st.frame_re[i + 3] };
        float[<4>] w = { st.hann[i], st.hann[i + 1], st.hann[i + 2], st.hann[i + 3] };
        float[<4>] w2 = { st.hann_sq[i], st.hann_sq[i + 1], st.hann_sq[i + 2], st.hann_sq[i + 3] };
        float[<4>] acc = { st.out_ola[idx0], st.out_ola[idx1], st.out_ola[idx2], st.out_ola[idx3] };
        float[<4>] nrm = { st.out_norm[idx0], st.out_norm[idx1], st.out_norm[idx2], st.out_norm[idx3] };

        float[<4>] new_acc = acc + y * w;
        float[<4>] new_nrm = nrm + w2;

        st.out_ola[idx0] = new_acc[0];
        st.out_ola[idx1] = new_acc[1];
        st.out_ola[idx2] = new_acc[2];
        st.out_ola[idx3] = new_acc[3];

        st.out_norm[idx0] = new_nrm[0];
        st.out_norm[idx1] = new_nrm[1];
        st.out_norm[idx2] = new_nrm[2];
        st.out_norm[idx3] = new_nrm[3];
    }

    st.in_read = (st.in_read + HOP_H) & RING_MASK;
    st.out_write = (st.out_write + HOP_H) & RING_MASK;
    st.buffered_in -= HOP_H;
    st.frames_processed++;
}

/// Stream `len` input samples through the circular STFT/OLA pipeline and write normalized output.
fn usz process_stream(StftPipeline* st, float* input, float* output, usz len, bool shape_spectrum)
{
    init(st);
    usz out_count = 0;

    for (usz n = 0; n < len; n++)
    {
        st.in_ring[st.in_write] = input[n];
        st.in_write = (st.in_write + 1) & RING_MASK;
        st.buffered_in++;

        if (st.buffered_in == FRAME_N)
        {
            process_frame(st, shape_spectrum);
            // Drain HOP_H normalized samples from the circular OLA ring
            for (usz h = 0; h < HOP_H; h++)
            {
                usz idx = st.out_read;
                float nrm = st.out_norm[idx];
                float val = nrm > 1e-6f ? (st.out_ola[idx] / nrm) : 0.0f;
                output[out_count++] = val;
                st.out_ola[idx] = 0.0f;
                st.out_norm[idx] = 0.0f;
                st.out_read = (idx + 1) & RING_MASK;
            }
        }
    }

    // Flush remaining buffered samples by zero-padding final hops
    usz tail_samples = FRAME_N;
    for (usz n = 0; n < tail_samples && out_count < len; n++)
    {
        st.in_ring[st.in_write] = 0.0f;
        st.in_write = (st.in_write + 1) & RING_MASK;
        st.buffered_in++;

        if (st.buffered_in == FRAME_N)
        {
            process_frame(st, shape_spectrum);
            for (usz h = 0; h < HOP_H && out_count < len; h++)
            {
                usz idx = st.out_read;
                float nrm = st.out_norm[idx];
                float val = nrm > 1e-6f ? (st.out_ola[idx] / nrm) : 0.0f;
                output[out_count++] = val;
                st.out_ola[idx] = 0.0f;
                st.out_norm[idx] = 0.0f;
                st.out_read = (idx + 1) & RING_MASK;
            }
        }
    }

    return out_count;
}
