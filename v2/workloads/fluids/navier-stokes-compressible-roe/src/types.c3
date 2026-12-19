module types;

const int NX = 64;
const int NY = 32;
const int NG = 2; // 2 ghost cells per side for 2nd-order MUSCL reconstruction
const int STRIDE_X = NX + 2 * NG;
const int STRIDE_Y = NY + 2 * NG;
const int NGRID = STRIDE_X * STRIDE_Y;

const float GAMMA = 1.4f;
const float GM1 = 0.4f;
const float RHO_MIN = 0.05f;
const float P_MIN = 0.02f;

// Conserved state vector U = [rho, rho*u, rho*v, E] mapped directly to Wasm SIMD128 f32x4!
alias StateVec = float[<4>];

struct EulerGrid
{
    StateVec[NGRID] u;
    StateVec[NGRID] u_stage;
    StateVec[NGRID] rhs;
    StateVec[NGRID] flux_x;
    StateVec[NGRID] flux_y;
    char[NGRID] solid;
}

fn int idx(int ix, int iy) @inline
{
    return (iy + NG) * STRIDE_X + (ix + NG);
}

fn float fabsf_s(float x) @inline
{
    return x < 0.0f ? -x : x;
}

fn float maxf_s(float a, float b) @inline
{
    return a > b ? a : b;
}

fn float minf_s(float a, float b) @inline
{
    return a < b ? a : b;
}

fn float sqrt_s(float x) @inline
{
    if (x <= 0.0f) return 0.0f;
    float g = x > 1.0f ? x * 0.5f : 1.0f;
    for (int i = 0; i < 6; i++)
    {
        g = 0.5f * (g + x / g);
    }
    return g;
}

fn StateVec cons_to_prim(StateVec u) @inline
{
    float rho = maxf_s(u[0], RHO_MIN);
    float inv_rho = 1.0f / rho;
    float vx = u[1] * inv_rho;
    float vy = u[2] * inv_rho;
    float ke = 0.5f * rho * (vx * vx + vy * vy);
    float p = maxf_s(GM1 * (u[3] - ke), P_MIN);
    return { rho, vx, vy, p };
}

fn StateVec prim_to_cons(StateVec w) @inline
{
    float rho = maxf_s(w[0], RHO_MIN);
    float vx = w[1];
    float vy = w[2];
    float p = maxf_s(w[3], P_MIN);
    float e = p / GM1 + 0.5f * rho * (vx * vx + vy * vy);
    return { rho, rho * vx, rho * vy, e };
}
