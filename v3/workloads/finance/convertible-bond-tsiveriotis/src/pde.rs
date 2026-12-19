use crate::instrument::ConvertibleBond;
use crate::tridiag::{shift_for_dividend, solve_tridiagonal};
use libm::{exp, fabs, log, sqrt};

extern "C" {
    fn tf_project_free_boundary(
        v_ptr: *mut f64,
        b_ptr: *mut f64,
        s_ptr: *const f64,
        n: i32,
        conv_ratio: f64,
        call_active: i32,
        call_price: f64,
        soft_call_trigger: f64,
        put_active: i32,
        put_price: f64,
        recovery: f64,
    ) -> i32;
}

pub struct PdeQuote {
    pub total_value: f64,
    pub cocb_floor: f64,
    pub equity_option_component: f64,
    pub delta: f64,
    pub gamma: f64,
    pub vega: f64,
    pub credit_dv01: f64,
    pub boundary_events: u32,
}

fn solve_tf_grid(
    cb: &ConvertibleBond,
    spot_override: f64,
    vol_override: f64,
    spread_override: f64,
    n_s: usize,
    n_t: usize,
) -> (f64, f64, f64, f64, u32) {
    let dt = cb.maturity / (n_t as f64);
    let x0 = log(spot_override.max(1e-4));
    let span = 4.2 * vol_override * sqrt(cb.maturity).max(0.5);
    let x_min = x0 - span;
    let x_max = x0 + span;
    let dx = (x_max - x_min) / ((n_s - 1) as f64);

    let mut s_grid = vec![0.0f64; n_s];
    for i in 0..n_s {
        s_grid[i] = exp(x_min + (i as f64) * dx);
    }

    let cpn_amt = cb.par * (cb.coupon_rate / (cb.coupon_freq as f64));
    let final_redemption = cb.par + cpn_amt;

    let mut v = vec![0.0f64; n_s];
    let mut b = vec![0.0f64; n_s];
    for i in 0..n_s {
        let parity = s_grid[i] * cb.conv_ratio;
        if parity >= final_redemption {
            v[i] = parity;
            b[i] = 0.0;
        } else {
            v[i] = final_redemption;
            b[i] = final_redemption;
        }
    }

    // Log-spot Crank-Nicolson operator coefficients:
    // dU/dt + 0.5*vol^2 * d2U/dx2 + (r - q - 0.5*vol^2)*dU/dx - r_disc * U = 0
    let sig2 = vol_override * vol_override;
    let drift = cb.risk_free - cb.div_yield - 0.5 * sig2;
    let alpha = 0.5 * sig2 / (dx * dx);
    let beta = drift / (2.0 * dx);

    let l_sub = alpha - beta;
    let l_sup = alpha + beta;

    let r_f = cb.risk_free;
    let r_c = spread_override;

    let mut a_v = vec![0.0f64; n_s];
    let mut d_v = vec![0.0f64; n_s];
    let mut c_v = vec![0.0f64; n_s];
    let mut rhs_v = vec![0.0f64; n_s];

    let mut a_b = vec![0.0f64; n_s];
    let mut d_b = vec![0.0f64; n_s];
    let mut c_b = vec![0.0f64; n_s];
    let mut rhs_b = vec![0.0f64; n_s];

    let mut v_next = vec![0.0f64; n_s];
    let mut b_next = vec![0.0f64; n_s];
    let mut c_prime = vec![0.0f64; n_s];
    let mut d_prime = vec![0.0f64; n_s];
    let mut work = vec![0.0f64; n_s];

    let mut boundary_events: u32 = 0;

    for step in (0..n_t).rev() {
        let t_curr = (step as f64) * dt;
        let t_next = ((step + 1) as f64) * dt;
        // Rannacher smoothing on first 2 backward steps (fully implicit theta=1.0), then theta=0.5
        let theta = if step >= n_t - 2 { 1.0 } else { 0.5 };
        let one_m_theta = 1.0 - theta;

        // Check discrete dividend crossing in (t_curr, t_next]
        for &td in &cb.discrete_div_times {
            if td > t_curr && td <= t_next {
                shift_for_dividend(&s_grid, &mut v, &mut work, cb.discrete_div_amt);
                shift_for_dividend(&s_grid, &mut b, &mut work, cb.discrete_div_amt);
            }
        }

        // Check semi-annual coupon payment crossing
        let cpn_period = 1.0 / (cb.coupon_freq as f64);
        let mut cpn_due = 0.0;
        let k_next = ((t_next + 1e-9) / cpn_period) as i32;
        let k_curr = ((t_curr + 1e-9) / cpn_period) as i32;
        if k_next > k_curr && step > 0 && step + 1 < n_t {
            cpn_due = cpn_amt;
        }

        // Build tridiagonal systems for B (debt floor) and V (coupled total value)
        // Boundary i=0 (S -> 0): B behaves like discounted redemption; V -> B
        let disc_b = exp(-(r_f + r_c) * dt);
        d_b[0] = 1.0;
        c_b[0] = 0.0;
        rhs_b[0] = b[0] * disc_b + cpn_due;

        d_v[0] = 1.0;
        c_v[0] = 0.0;
        rhs_v[0] = v[0] * disc_b + cpn_due;

        // Boundary i=n_s-1 (S -> infinity): linearity d2V/dx2 ~ 0 -> Dirichlet conversion parity
        a_b[n_s - 1] = 0.0;
        d_b[n_s - 1] = 1.0;
        rhs_b[n_s - 1] = 0.0;

        a_v[n_s - 1] = 0.0;
        d_v[n_s - 1] = 1.0;
        rhs_v[n_s - 1] = s_grid[n_s - 1] * cb.conv_ratio * exp(-cb.div_yield * (cb.maturity - t_curr));

        for i in 1..(n_s - 1) {
            let l_diag_b = -(2.0 * alpha + r_f + r_c);
            let l_diag_v = -(2.0 * alpha + r_f);

            // B matrix & RHS
            a_b[i] = -theta * dt * l_sub;
            d_b[i] = 1.0 - theta * dt * l_diag_b;
            c_b[i] = -theta * dt * l_sup;
            rhs_b[i] = b[i]
                + one_m_theta * dt * (l_sub * b[i - 1] + l_diag_b * b[i] + l_sup * b[i + 1])
                + cpn_due;

            // V matrix & coupled RHS: coupling term -r_c * B
            a_v[i] = -theta * dt * l_sub;
            d_v[i] = 1.0 - theta * dt * l_diag_v;
            c_v[i] = -theta * dt * l_sup;
            let b_avg = 0.5 * (b[i] + b_next[i]); // updated below after solving B
            let _ = b_avg;
            rhs_v[i] = v[i]
                + one_m_theta * dt * (l_sub * v[i - 1] + l_diag_v * v[i] + l_sup * v[i + 1])
                + cpn_due;
        }

        solve_tridiagonal(&a_b, &d_b, &c_b, &rhs_b, &mut c_prime, &mut d_prime, &mut b_next);
        for i in 1..(n_s - 1) {
            // Add Tsiveriotis-Fernandes credit-risky debt coupling: -r_c * B_avg * dt
            rhs_v[i] -= dt * r_c * (theta * b_next[i] + one_m_theta * b[i]);
        }
        solve_tridiagonal(&a_v, &d_v, &c_v, &rhs_v, &mut c_prime, &mut d_prime, &mut v_next);

        v.copy_from_slice(&v_next);
        b.copy_from_slice(&b_next);

        let call_active = if t_curr >= cb.call_start { 1 } else { 0 };
        let put_active = if t_curr >= cb.put_start && t_curr <= cb.put_end {
            1
        } else {
            0
        };
        let soft_trigger = cb.call_price * cb.soft_call_ratio;

        let ev = unsafe {
            tf_project_free_boundary(
                v.as_mut_ptr(),
                b.as_mut_ptr(),
                s_grid.as_ptr(),
                n_s as i32,
                cb.conv_ratio,
                call_active,
                cb.call_price,
                soft_trigger,
                put_active,
                cb.put_price,
                cb.recovery,
            )
        };
        boundary_events = boundary_events.wrapping_add((ev as u32) & 0xFFFF);
        boundary_events = boundary_events.wrapping_add(((ev as u32) >> 16) & 0xFFFF);
    }

    // Center index corresponds to x0 = log(spot_override) when n_s is odd, or interpolate
    let mid = (n_s - 1) / 2;
    let val = v[mid];
    let floor_val = b[mid];
    let delta = (v[mid + 1] - v[mid - 1]) / (s_grid[mid + 1] - s_grid[mid - 1]);
    let ds_up = s_grid[mid + 1] - s_grid[mid];
    let ds_dn = s_grid[mid] - s_grid[mid - 1];
    let gamma = 2.0 * ((v[mid + 1] - v[mid]) / ds_up - (v[mid] - v[mid - 1]) / ds_dn)
        / (ds_up + ds_dn);

    (val, floor_val, delta, gamma, boundary_events)
}

pub fn price_convertible_tsiveriotis(cb: &ConvertibleBond) -> PdeQuote {
    const NS: usize = 121;
    const NT: usize = 72;

    let (val0, floor0, delta, gamma, ev) =
        solve_tf_grid(cb, cb.spot, cb.vol, cb.credit_spread, NS, NT);

    let (val_vup, _, _, _, _) =
        solve_tf_grid(cb, cb.spot, cb.vol + 0.01, cb.credit_spread, 81, 48);
    let (val_base_coarse, _, _, _, _) =
        solve_tf_grid(cb, cb.spot, cb.vol, cb.credit_spread, 81, 48);
    let (val_sup, _, _, _, _) =
        solve_tf_grid(cb, cb.spot, cb.vol, cb.credit_spread + 0.0001, 81, 48);

    let vega = (val_vup - val_base_coarse) / 0.01;
    let credit_dv01 = val_sup - val_base_coarse;
    let eq_opt = fabs(val0 - floor0);

    PdeQuote {
        total_value: val0,
        cocb_floor: floor0,
        equity_option_component: eq_opt,
        delta,
        gamma,
        vega,
        credit_dv01,
        boundary_events: ev,
    }
}
