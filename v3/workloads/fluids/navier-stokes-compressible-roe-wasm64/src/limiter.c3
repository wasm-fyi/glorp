module limiter;
import types;

fn float van_leer_slope(float dl, float dr) @inline
{
    float prod = dl * dr;
    if (prod <= 0.0f) return 0.0f;
    return (2.0f * prod) / (dl + dr);
}

fn float minmod_slope(float dl, float dr) @inline
{
    if (dl * dr <= 0.0f) return 0.0f;
    return types::fabsf_s(dl) < types::fabsf_s(dr) ? dl : dr;
}

fn StateVec muscl_slope_4(StateVec w_m, StateVec w_c, StateVec w_p) @inline
{
    // Van Leer TVD slope limiter on primitive [rho, u, v, p] vector lanes
    StateVec dl = w_c - w_m;
    StateVec dr = w_p - w_c;
    return {
        van_leer_slope(dl[0], dr[0]),
        van_leer_slope(dl[1], dr[1]),
        van_leer_slope(dl[2], dr[2]),
        van_leer_slope(dl[3], dr[3])
    };
}

fn void reconstruct_interface(
    StateVec u_m1, StateVec u_0, StateVec u_p1, StateVec u_p2,
    StateVec* out_ul, StateVec* out_ur) @inline
{
    StateVec w_m1 = types::cons_to_prim(u_m1);
    StateVec w_0  = types::cons_to_prim(u_0);
    StateVec w_p1 = types::cons_to_prim(u_p1);
    StateVec w_p2 = types::cons_to_prim(u_p2);

    StateVec s_l = muscl_slope_4(w_m1, w_0, w_p1);
    StateVec s_r = muscl_slope_4(w_0, w_p1, w_p2);

    StateVec half_v = { 0.5f, 0.5f, 0.5f, 0.5f };
    StateVec w_l = w_0  + half_v * s_l;
    StateVec w_r = w_p1 - half_v * s_r;

    *out_ul = types::prim_to_cons(w_l);
    *out_ur = types::prim_to_cons(w_r);
}
