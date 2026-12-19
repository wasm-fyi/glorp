module hardy_cross;

import math_util;
import colebrook;
import network;

struct SolveStats {
    uint iterations;
    double max_loop_head_err;
    double max_node_mass_err;
    double total_head_dissipated;
    bool converged;
}

fn void update_pipe_hydraulics(Pipe* p, ColebrookLut* lut, double* out_dh_dq) {
    double area = 0.25 * math_util::PI * p.diameter * p.diameter;
    double abs_q = math_util::fabs(p.flow);
    double vel = abs_q / area;
    double re = (vel * p.diameter) / network::KINEMATIC_VISC;
    double rel_rough = p.roughness / p.diameter;

    double f = colebrook::lut_lookup(lut, re, rel_rough);
    p.friction_f = f;

    double denom = 2.0 * network::GRAVITY * area * area;
    double resistance = (f * (p.length / p.diameter) + p.minor_k) / denom;

    // Regularize near Q = 0 so derivative stays strictly positive and smooth
    double q_eff = math_util::fmax_d(abs_q, 1e-7);
    p.head_loss = resistance * p.flow * q_eff;
    *out_dh_dq = 2.0 * resistance * q_eff;
}

fn void compute_nodal_hgl(PipeNetwork* net) {
    bool[network::MAX_NODES] visited;
    uint[network::MAX_NODES] queue;
    uint head = 0;
    uint tail = 0;

    for (uint i = 0; i < net.num_nodes; i++) {
        visited[i] = false;
        if (net.nodes[i].is_reservoir) {
            net.nodes[i].hgl = net.nodes[i].fixed_head;
            visited[i] = true;
            queue[tail++] = i;
        }
    }

    if (tail == 0 && net.num_nodes > 0) {
        net.nodes[0].hgl = net.nodes[0].elevation + 40.0;
        visited[0] = true;
        queue[tail++] = 0;
    }

    while (head < tail) {
        uint u = queue[head++];
        for (uint e = 0; e < net.num_pipes; e++) {
            Pipe* p = &net.pipes[e];
            if (p.from_node == u && !visited[p.to_node]) {
                net.nodes[p.to_node].hgl = net.nodes[u].hgl - p.head_loss;
                visited[p.to_node] = true;
                queue[tail++] = p.to_node;
            } else if (p.to_node == u && !visited[p.from_node]) {
                net.nodes[p.from_node].hgl = net.nodes[u].hgl + p.head_loss;
                visited[p.from_node] = true;
                queue[tail++] = p.from_node;
            }
        }
    }
}

fn double max_nodal_imbalance(PipeNetwork* net) {
    double[network::MAX_NODES] balance;
    for (uint i = 0; i < net.num_nodes; i++) {
        balance[i] = -net.nodes[i].demand;
    }
    for (uint e = 0; e < net.num_pipes; e++) {
        Pipe* p = &net.pipes[e];
        balance[p.from_node] -= p.flow;
        balance[p.to_node] += p.flow;
    }
    double max_err = 0.0;
    for (uint i = 0; i < net.num_nodes; i++) {
        if (net.nodes[i].is_reservoir) continue;
        double err = math_util::fabs(balance[i]);
        if (err > max_err) max_err = err;
    }
    return max_err;
}

fn SolveStats solve_network(PipeNetwork* net, ColebrookLut* lut, uint max_iters, double tol) {
    SolveStats stats = (SolveStats) { 0, 0.0, 0.0, 0.0, false };
    double[network::MAX_PIPES] dh_dq;

    for (uint iter = 0; iter < max_iters; iter++) {
        double max_loop_err = 0.0;
        double max_dq = 0.0;

        for (uint l = 0; l < net.num_loops; l++) {
            LoopIncidence* lp = &net.loops[l];
            double sum_hf = 0.0;
            double sum_dh = 0.0;

            for (uint k = 0; k < lp.count; k++) {
                uint pid = lp.pipe_idx[k];
                double s = lp.sign[k];
                double deriv = 0.0;
                update_pipe_hydraulics(&net.pipes[pid], lut, &deriv);
                sum_hf += s * net.pipes[pid].head_loss;
                sum_dh += deriv;
            }

            double abs_hf = math_util::fabs(sum_hf);
            if (abs_hf > max_loop_err) max_loop_err = abs_hf;

            if (sum_dh > 1e-12) {
                double dq = -sum_hf / sum_dh;
                // Gentle damping for large multi-loop grids during early iterations
                if (iter < 8) dq *= 0.85;
                if (math_util::fabs(dq) > max_dq) max_dq = math_util::fabs(dq);
                for (uint k = 0; k < lp.count; k++) {
                    uint pid = lp.pipe_idx[k];
                    net.pipes[pid].flow += lp.sign[k] * dq;
                }
            }
        }

        stats.iterations = iter + 1;
        stats.max_loop_head_err = max_loop_err;
        if (max_loop_err < tol && max_dq < 1e-8) {
            stats.converged = true;
            break;
        }
    }

    // Final hydraulic refresh on all pipes (including any non-loop trunk pipes)
    double total_diss = 0.0;
    for (uint e = 0; e < net.num_pipes; e++) {
        double dummy = 0.0;
        update_pipe_hydraulics(&net.pipes[e], lut, &dummy);
        total_diss += math_util::fabs(net.pipes[e].head_loss * net.pipes[e].flow);
    }
    compute_nodal_hgl(net);
    stats.max_node_mass_err = max_nodal_imbalance(net);
    stats.total_head_dissipated = total_diss;
    return stats;
}
