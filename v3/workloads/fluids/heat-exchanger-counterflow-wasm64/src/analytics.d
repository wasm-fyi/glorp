module analytics;

import math_d;
import exchanger;

extern(C) @nogc nothrow:

struct ThermalMetrics {
    double th_out;
    double tc_out;
    double q_hot;
    double q_cold;
    double energy_rel_err;
    double eff_numerical;
    double eff_ntu_ideal;
    double lmtd;
}

double compute_ntu(const ExchangerConfig* cfg) {
    double inv_ua = (1.0 / cfg.ua_hot) + (1.0 / cfg.ua_cold);
    double ua_tot = 1.0 / inv_ua;
    double c_min = min_d(cfg.cap_hot, cfg.cap_cold);
    return ua_tot / c_min;
}

double ideal_counterflow_eff(double ntu, double cr) {
    if (abs_d(1.0 - cr) < 1e-6) {
        return ntu / (1.0 + ntu);
    }
    double e = exp_d(-ntu * (1.0 - cr));
    return (1.0 - e) / (1.0 - cr * e);
}

ThermalMetrics evaluate_metrics(const ExchangerState* st, const ExchangerConfig* cfg) {
    ThermalMetrics m;
    m.th_out = st.th[N_NODES - 1];
    m.tc_out = st.tc[0];
    m.q_hot = cfg.cap_hot * (cfg.t_hot_in - m.th_out);
    m.q_cold = cfg.cap_cold * (m.tc_out - cfg.t_cold_in);
    m.energy_rel_err = abs_d(m.q_hot - m.q_cold) / (abs_d(m.q_hot) + 1e-9);

    double c_min = min_d(cfg.cap_hot, cfg.cap_cold);
    double c_max = cfg.cap_hot > cfg.cap_cold ? cfg.cap_hot : cfg.cap_cold;
    double cr = c_min / c_max;
    double q_max = c_min * (cfg.t_hot_in - cfg.t_cold_in);
    m.eff_numerical = 0.5 * (m.q_hot + m.q_cold) / q_max;

    double ntu = compute_ntu(cfg);
    m.eff_ntu_ideal = ideal_counterflow_eff(ntu, cr);

    double dt1 = cfg.t_hot_in - m.tc_out;
    double dt2 = m.th_out - cfg.t_cold_in;
    if (dt1 > 1e-6 && dt2 > 1e-6) {
        if (abs_d(dt1 - dt2) < 1e-5) {
            m.lmtd = 0.5 * (dt1 + dt2);
        } else {
            m.lmtd = (dt1 - dt2) / ln_d(dt1 / dt2);
        }
    } else {
        m.lmtd = 0.0;
    }
    return m;
}
