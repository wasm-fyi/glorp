module roe_flux;
import types;

fn float harten_entropy_fix(float lambda, float delta) @inline
{
    float abs_l = types::fabsf_s(lambda);
    if (abs_l >= delta) return abs_l;
    return (lambda * lambda + delta * delta) / (2.0f * delta);
}

fn StateVec compute_roe_flux_dir(StateVec ul, StateVec ur, bool is_x)
{
    // Primitive variables left and right
    float rhol = types::maxf_s(ul[0], types::RHO_MIN);
    float inv_rl = 1.0f / rhol;
    float u_l = ul[1] * inv_rl;
    float v_l = ul[2] * inv_rl;
    float p_l = types::maxf_s(types::GM1 * (ul[3] - 0.5f * rhol * (u_l * u_l + v_l * v_l)), types::P_MIN);
    float hl = (ul[3] + p_l) * inv_rl;

    float rhor = types::maxf_s(ur[0], types::RHO_MIN);
    float inv_rr = 1.0f / rhor;
    float u_r = ur[1] * inv_rr;
    float v_r = ur[2] * inv_rr;
    float p_r = types::maxf_s(types::GM1 * (ur[3] - 0.5f * rhor * (u_r * u_r + v_r * v_r)), types::P_MIN);
    float hr = (ur[3] + p_r) * inv_rr;

    // Normal and tangential velocity components
    float un_l = is_x ? u_l : v_l;
    float ut_l = is_x ? v_l : u_l;
    float un_r = is_x ? u_r : v_r;
    float ut_r = is_x ? v_r : u_r;

    // Physical Euler fluxes F_L and F_R
    StateVec fl;
    StateVec fr;
    if (is_x)
    {
        fl = { rhol * u_l, rhol * u_l * u_l + p_l, rhol * u_l * v_l, (ul[3] + p_l) * u_l };
        fr = { rhor * u_r, rhor * u_r * u_r + p_r, rhor * u_r * v_r, (ur[3] + p_r) * u_r };
    }
    else
    {
        fl = { rhol * v_l, rhol * u_l * v_l, rhol * v_l * v_l + p_l, (ul[3] + p_l) * v_l };
        fr = { rhor * v_r, rhor * u_r * v_r, rhor * v_r * v_r + p_r, (ur[3] + p_r) * v_r };
    }

    // Roe-averaged state
    float sq_rl = types::sqrt_s(rhol);
    float sq_rr = types::sqrt_s(rhor);
    float inv_sum_sq = 1.0f / (sq_rl + sq_rr);

    float roe_rho = sq_rl * sq_rr;
    float roe_un = (sq_rl * un_l + sq_rr * un_r) * inv_sum_sq;
    float roe_ut = (sq_rl * ut_l + sq_rr * ut_r) * inv_sum_sq;
    float roe_h  = (sq_rl * hl + sq_rr * hr) * inv_sum_sq;
    float q2 = roe_un * roe_un + roe_ut * roe_ut;
    float roe_c2 = types::maxf_s(types::GM1 * (roe_h - 0.5f * q2), 0.01f);
    float roe_c = types::sqrt_s(roe_c2);
    float inv_c = 1.0f / roe_c;
    float inv_c2 = 1.0f / roe_c2;

    // Jumps across interface
    float drho = rhor - rhol;
    float dun = un_r - un_l;
    float dut = ut_r - ut_l;
    float dp = p_r - p_l;

    // Wave strengths alpha_1..alpha_4
    float a1 = 0.5f * (dp - roe_rho * roe_c * dun) * inv_c2;
    float a2 = drho - dp * inv_c2;
    float a3 = roe_rho * dut;
    float a4 = 0.5f * (dp + roe_rho * roe_c * dun) * inv_c2;

    // Eigenvalues with Harten entropy fix for Prandtl-Meyer expansion stability
    float delta = 0.12f * roe_c;
    float l1 = harten_entropy_fix(roe_un - roe_c, delta);
    float l2 = types::fabsf_s(roe_un);
    float l3 = l2;
    float l4 = harten_entropy_fix(roe_un + roe_c, delta);

    // Right eigenvectors projected back to (x, y)
    StateVec r1, r2, r3, r4;
    if (is_x)
    {
        r1 = { 1.0f, roe_un - roe_c, roe_ut, roe_h - roe_un * roe_c };
        r2 = { 1.0f, roe_un,         roe_ut, 0.5f * q2 };
        r3 = { 0.0f, 0.0f,           1.0f,   roe_ut };
        r4 = { 1.0f, roe_un + roe_c, roe_ut, roe_h + roe_un * roe_c };
    }
    else
    {
        r1 = { 1.0f, roe_ut, roe_un - roe_c, roe_h - roe_un * roe_c };
        r2 = { 1.0f, roe_ut, roe_un,         0.5f * q2 };
        r3 = { 0.0f, 1.0f,   0.0f,           roe_ut };
        r4 = { 1.0f, roe_ut, roe_un + roe_c, roe_h + roe_un * roe_c };
    }

    StateVec w1 = { l1 * a1, l1 * a1, l1 * a1, l1 * a1 };
    StateVec w2 = { l2 * a2, l2 * a2, l2 * a2, l2 * a2 };
    StateVec w3 = { l3 * a3, l3 * a3, l3 * a3, l3 * a3 };
    StateVec w4 = { l4 * a4, l4 * a4, l4 * a4, l4 * a4 };
    StateVec diss = w1 * r1 + w2 * r2 + w3 * r3 + w4 * r4;

    StateVec half_v = { 0.5f, 0.5f, 0.5f, 0.5f };
    return half_v * (fl + fr - diss);
}

fn float max_wavespeed(StateVec u) @inline
{
    StateVec w = types::cons_to_prim(u);
    float c = types::sqrt_s(types::GAMMA * w[3] / w[0]);
    return types::maxf_s(types::fabsf_s(w[1]), types::fabsf_s(w[2])) + c;
}
