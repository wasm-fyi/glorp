module exchanger;

extern(C) @nogc nothrow:

enum int N_NODES = 96;

struct ExchangerConfig {
    double length;     /* m */
    double u_hot;      /* hot fluid velocity m/s (+x) */
    double u_cold;     /* cold fluid velocity m/s (-x) */
    double cap_hot;    /* C_h = mdot_h * cp_h (W/K) */
    double cap_cold;   /* C_c = mdot_c * cp_c (W/K) */
    double ua_hot;     /* h_h * A_h (W/K) */
    double ua_cold;    /* h_c * A_c (W/K) */
    double tau_h;      /* hot fluid residence time L/u_h (s) */
    double tau_c;      /* cold fluid residence time L/u_c (s) */
    double cap_wall;   /* total wall thermal mass M_w * cp_w (J/K) */
    double cond_wall;  /* axial wall conduction parameter lambda = k_w*A_w / (L * C_min) */
    double t_hot_in;   /* K */
    double t_cold_in;  /* K */
    double t_init;     /* K */
}

struct ExchangerState {
    double[N_NODES] th;
    double[N_NODES] tc;
    double[N_NODES] tw;
    double[N_NODES] th_next;
    double[N_NODES] tc_next;
    double[N_NODES] tw_next;
    double time;
}

void init_exchanger(ExchangerState* st, const ExchangerConfig* cfg) {
    st.time = 0.0;
    for (int i = 0; i < N_NODES; i++) {
        st.th[i] = cfg.t_init;
        st.tc[i] = cfg.t_init;
        st.tw[i] = cfg.t_init;
    }
}

void step_exchanger(ExchangerState* st, const ExchangerConfig* cfg, double dt) {
    double dx = cfg.length / cast(double)N_NODES;
    double cfl_h = cfg.u_hot * dt / dx;
    double cfl_c = cfg.u_cold * dt / dx;

    /* Fluid node thermal capacities: C_fluid_node = (cap * tau / L) * dx */
    double c_node_h = cfg.cap_hot * (dx / cfg.u_hot);
    double c_node_c = cfg.cap_cold * (dx / cfg.u_cold);
    double c_node_w = cfg.cap_wall / cast(double)N_NODES;
    double ua_node_h = cfg.ua_hot / cast(double)N_NODES;
    double ua_node_c = cfg.ua_cold / cast(double)N_NODES;

    double c_min = cfg.cap_hot < cfg.cap_cold ? cfg.cap_hot : cfg.cap_cold;
    double kw_aw = cfg.cond_wall * cfg.length * c_min; /* k_w * A_w */
    double diff_coeff = (kw_aw / (dx * dx)) * dx / c_node_w;

    for (int i = 0; i < N_NODES; i++) {
        /* Hot stream upwind: flows from i=0 to i=N-1 */
        double th_up = (i == 0) ? cfg.t_hot_in : st.th[i - 1];
        double q_hw = ua_node_h * (st.tw[i] - st.th[i]);
        st.th_next[i] = st.th[i] - cfl_h * (st.th[i] - th_up) + (dt / c_node_h) * q_hw;

        /* Cold stream upwind: flows from i=N-1 to i=0 */
        double tc_up = (i == N_NODES - 1) ? cfg.t_cold_in : st.tc[i + 1];
        double q_cw = ua_node_c * (st.tw[i] - st.tc[i]);
        st.tc_next[i] = st.tc[i] - cfl_c * (st.tc[i] - tc_up) + (dt / c_node_c) * q_cw;

        /* Convective source into wall before sub-stepped axial conduction */
        st.tw_next[i] = st.tw[i] - dt * ((q_hw + q_cw) / c_node_w);
    }

    for (int i = 0; i < N_NODES; i++) {
        st.th[i] = st.th_next[i];
        st.tc[i] = st.tc_next[i];
        st.tw[i] = st.tw_next[i];
    }

    /* Sub-stepped explicit axial wall conduction for unconditional Fourier stability */
    enum int WALL_SUB = 16;
    double dt_sub = dt / cast(double)WALL_SUB;
    double alpha = diff_coeff * dt_sub;
    for (int s = 0; s < WALL_SUB; s++) {
        for (int i = 0; i < N_NODES; i++) {
            double tw_left = (i == 0) ? st.tw[0] : st.tw[i - 1];
            double tw_right = (i == N_NODES - 1) ? st.tw[N_NODES - 1] : st.tw[i + 1];
            st.tw_next[i] = st.tw[i] + alpha * (tw_left - 2.0 * st.tw[i] + tw_right);
        }
        for (int i = 0; i < N_NODES; i++) {
            st.tw[i] = st.tw_next[i];
        }
    }
    st.time += dt;
}
