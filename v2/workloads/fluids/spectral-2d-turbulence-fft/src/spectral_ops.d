module spectral_ops;

import core.simd : float4;
import core.math : c_sqrt = sqrt;

extern (C) @nogc nothrow:

void glorp_heap_reset();
void* memcpy(void* dst, const(void)* src, size_t n);
void* memset(void* dst, int c, size_t n);
double sin(double x);
double cos(double x);
double exp(double x);

pragma(inline, true)
double d_sqrt(double x) {
    return c_sqrt(x);
}

struct KissCpx {
    float r;
    float i;
}

alias KissFftCfg = void*;

KissFftCfg kiss_fft_alloc(int nfft, int inverse_fft, void* mem, size_t* lenmem);
void kiss_fft(KissFftCfg cfg, const(KissCpx)* fin, KissCpx* fout);

enum uint N = 64;
enum uint N2 = N * N;
enum float INV_N2 = 1.0f / cast(float) N2;
enum int K_DEALIAS = 21; // 2/3 Orszag dealiasing cutoff: |kx| < 21 && |ky| < 21

struct SpectralContext {
    KissFftCfg fwd_cfg;
    KissFftCfg inv_cfg;

    float[N] kx;
    float[N] ky;
    float[N2] k2;
    float[N2] inv_k2;
    float[N2] k4;
    ubyte[N2] dealias_mask; // 1 if active mode, 0 if truncated by 2/3 rule

    // Scratch transpose & 1D row buffers
    KissCpx[N2] tmp_grid;
    KissCpx[N] line_in;
    KissCpx[N] line_out;

    // Spectral velocity & vorticity gradient workspaces
    KissCpx[N2] psi_hat;
    KissCpx[N2] u_hat;
    KissCpx[N2] v_hat;
    KissCpx[N2] dwdx_hat;
    KissCpx[N2] dwdy_hat;

    // Physical space grids (real parts unpacked for SIMD128 Jacobian)
    KissCpx[N2] cpx_tmp;
    float[N2] u_phys;
    float[N2] v_phys;
    float[N2] dwdx_phys;
    float[N2] dwdy_phys;
    float[N2] jac_phys;
}

void initSpectralContext(SpectralContext* ctx) {
    ctx.fwd_cfg = kiss_fft_alloc(cast(int) N, 0, null, null);
    ctx.inv_cfg = kiss_fft_alloc(cast(int) N, 1, null, null);

    for (uint i = 0; i < N; i++) {
        int signed_k = (i <= N / 2) ? cast(int) i : (cast(int) i - cast(int) N);
        ctx.kx[i] = cast(float) signed_k;
        ctx.ky[i] = cast(float) signed_k;
    }

    for (uint y = 0; y < N; y++) {
        float kyy = ctx.ky[y];
        int iky = cast(int) kyy;
        int aky = iky < 0 ? -iky : iky;
        for (uint x = 0; x < N; x++) {
            float kxx = ctx.kx[x];
            int ikx = cast(int) kxx;
            int akx = ikx < 0 ? -ikx : ikx;
            uint idx = y * N + x;
            float kk = kxx * kxx + kyy * kyy;
            ctx.k2[idx] = kk;
            ctx.inv_k2[idx] = (kk > 0.0f) ? (1.0f / kk) : 0.0f;
            ctx.k4[idx] = kk * kk;
            ctx.dealias_mask[idx] = (akx < K_DEALIAS && aky < K_DEALIAS) ? 1 : 0;
        }
    }
}

void fft2dForward(SpectralContext* ctx, const(KissCpx)* input, KissCpx* output) {
    // 1. Transform each row (X direction)
    for (uint y = 0; y < N; y++) {
        const(KissCpx)* row = input + y * N;
        KissCpx* dst_row = ctx.tmp_grid.ptr + y * N;
        kiss_fft(ctx.fwd_cfg, row, dst_row);
    }
    // 2. Transform each column (Y direction) via strided gather/scatter
    for (uint x = 0; x < N; x++) {
        for (uint y = 0; y < N; y++) {
            ctx.line_in[y] = ctx.tmp_grid[y * N + x];
        }
        kiss_fft(ctx.fwd_cfg, ctx.line_in.ptr, ctx.line_out.ptr);
        for (uint y = 0; y < N; y++) {
            output[y * N + x] = ctx.line_out[y];
        }
    }
}

void fft2dInverse(SpectralContext* ctx, const(KissCpx)* input, KissCpx* output) {
    for (uint y = 0; y < N; y++) {
        const(KissCpx)* row = input + y * N;
        KissCpx* dst_row = ctx.tmp_grid.ptr + y * N;
        kiss_fft(ctx.inv_cfg, row, dst_row);
    }
    for (uint x = 0; x < N; x++) {
        for (uint y = 0; y < N; y++) {
            ctx.line_in[y] = ctx.tmp_grid[y * N + x];
        }
        kiss_fft(ctx.inv_cfg, ctx.line_in.ptr, ctx.line_out.ptr);
        for (uint y = 0; y < N; y++) {
            KissCpx c = ctx.line_out[y];
            output[y * N + x] = KissCpx(c.r * INV_N2, c.i * INV_N2);
        }
    }
}

void applyDealiasMask(const(SpectralContext)* ctx, KissCpx* field) {
    for (uint i = 0; i < N2; i++) {
        if (ctx.dealias_mask[i] == 0) {
            field[i] = KissCpx(0.0f, 0.0f);
        }
    }
}

// Evaluates RHS of 2D vorticity transport in Fourier space:
//   d(omega_hat)/dt = -FFT(u * dw/dx + v * dw/dy) - nu4 * k^4 * omega_hat - ekman * omega_hat
void computeVorticityRhs(
    SpectralContext* ctx,
    const(KissCpx)* w_hat,
    KissCpx* rhs_hat,
    float nu4,
    float ekman
) {
    // 1. Solve Poisson streamfunction & spectral velocity/vorticity-gradient operators
    //    psi_hat = w_hat / k^2  (from -laplacian(psi) = omega -> k^2 * psi_hat = w_hat)
    //    u = d(psi)/dy  -> u_hat = i * ky * psi_hat = (-ky * psi_i, ky * psi_r)
    //    v = -d(psi)/dx -> v_hat = -i * kx * psi_hat = (kx * psi_i, -kx * psi_r)
    //    dw/dx -> i * kx * w_hat = (-kx * w_i, kx * w_r)
    //    dw/dy -> i * ky * w_hat = (-ky * w_i, ky * w_r)
    for (uint y = 0; y < N; y++) {
        float kyy = ctx.ky[y];
        uint row = y * N;
        for (uint x = 0; x < N; x++) {
            uint idx = row + x;
            if (ctx.dealias_mask[idx] == 0 || (x == 0 && y == 0)) {
                ctx.psi_hat[idx] = KissCpx(0.0f, 0.0f);
                ctx.u_hat[idx] = KissCpx(0.0f, 0.0f);
                ctx.v_hat[idx] = KissCpx(0.0f, 0.0f);
                ctx.dwdx_hat[idx] = KissCpx(0.0f, 0.0f);
                ctx.dwdy_hat[idx] = KissCpx(0.0f, 0.0f);
                continue;
            }
            float kxx = ctx.kx[x];
            KissCpx wh = w_hat[idx];
            float ik2 = ctx.inv_k2[idx];
            float pr = wh.r * ik2;
            float pi = wh.i * ik2;

            ctx.psi_hat[idx] = KissCpx(pr, pi);
            ctx.u_hat[idx] = KissCpx(-kyy * pi, kyy * pr);
            ctx.v_hat[idx] = KissCpx(kxx * pi, -kxx * pr);
            ctx.dwdx_hat[idx] = KissCpx(-kxx * wh.i, kxx * wh.r);
            ctx.dwdy_hat[idx] = KissCpx(-kyy * wh.i, kyy * wh.r);
        }
    }

    // 2. Inverse 2D FFT to physical space
    fft2dInverse(ctx, ctx.u_hat.ptr, ctx.cpx_tmp.ptr);
    for (uint i = 0; i < N2; i++) ctx.u_phys[i] = ctx.cpx_tmp[i].r;

    fft2dInverse(ctx, ctx.v_hat.ptr, ctx.cpx_tmp.ptr);
    for (uint i = 0; i < N2; i++) ctx.v_phys[i] = ctx.cpx_tmp[i].r;

    fft2dInverse(ctx, ctx.dwdx_hat.ptr, ctx.cpx_tmp.ptr);
    for (uint i = 0; i < N2; i++) ctx.dwdx_phys[i] = ctx.cpx_tmp[i].r;

    fft2dInverse(ctx, ctx.dwdy_hat.ptr, ctx.cpx_tmp.ptr);
    for (uint i = 0; i < N2; i++) ctx.dwdy_phys[i] = ctx.cpx_tmp[i].r;

    // 3. SIMD128 nonlinear advection product J = u * dwdx + v * dwdy
    float4* pu = cast(float4*) ctx.u_phys.ptr;
    float4* pv = cast(float4*) ctx.v_phys.ptr;
    float4* px = cast(float4*) ctx.dwdx_phys.ptr;
    float4* py = cast(float4*) ctx.dwdy_phys.ptr;
    float4* pjac = cast(float4*) ctx.jac_phys.ptr;
    enum uint NVEC = N2 / 4;
    for (uint i = 0; i < NVEC; i++) {
        pjac[i] = pu[i] * px[i] + pv[i] * py[i];
    }

    for (uint i = 0; i < N2; i++) {
        ctx.cpx_tmp[i] = KissCpx(ctx.jac_phys[i], 0.0f);
    }

    // 4. Forward 2D FFT of nonlinear Jacobian -> rhs_hat
    fft2dForward(ctx, ctx.cpx_tmp.ptr, rhs_hat);

    // 5. Apply 2/3 Orszag dealiasing + subtract hyperviscosity (nu4 * k^4) & Ekman drag
    for (uint i = 0; i < N2; i++) {
        if (ctx.dealias_mask[i] == 0) {
            rhs_hat[i] = KissCpx(0.0f, 0.0f);
        } else {
            float damp = nu4 * ctx.k4[i] + ekman;
            KissCpx wh = w_hat[i];
            KissCpx jh = rhs_hat[i];
            rhs_hat[i] = KissCpx(-jh.r - damp * wh.r, -jh.i - damp * wh.i);
        }
    }
}
