module main;

import math_util;
import colebrook;
import network;
import hardy_cross;

ColebrookLut g_lut;
PipeNetwork g_net;

// Scenario 1: Classic 2-loop 7-pipe municipal distribution benchmark
fn void build_two_loop_benchmark(PipeNetwork* net) {
    network::net_reset(net);
    // Node 0: Reservoir supply (+0.300 m^3/s net inflow -> demand = -0.300)
    network::net_add_node(net, 50.0, -0.300, true, 90.0);
    network::net_add_node(net, 42.0,  0.050, false, 0.0);
    network::net_add_node(net, 40.0,  0.075, false, 0.0);
    network::net_add_node(net, 38.0,  0.060, false, 0.0);
    network::net_add_node(net, 36.0,  0.065, false, 0.0);
    network::net_add_node(net, 35.0,  0.050, false, 0.0);

    // Initial mass-balanced flows around the 2 loops:
    // Loop 0: 0->1 (p0), 1->2 (p1), 2->3 (p2), 0->3 (p3 reversed)
    // Loop 1: 1->4 (p4), 4->5 (p5), 5->2 (p6), 1->2 (p1 reversed)
    uint p0 = network::net_add_pipe(net, 0, 1, 450.0, 0.35, 0.00015, 0.8, 0.180);
    uint p1 = network::net_add_pipe(net, 1, 2, 320.0, 0.25, 0.00015, 0.5, 0.045);
    uint p2 = network::net_add_pipe(net, 3, 2, 400.0, 0.20, 0.00020, 0.4, 0.040);
    uint p3 = network::net_add_pipe(net, 0, 3, 500.0, 0.30, 0.00015, 0.6, 0.120);
    uint p4 = network::net_add_pipe(net, 1, 4, 380.0, 0.25, 0.00015, 0.5, 0.085);
    uint p5 = network::net_add_pipe(net, 4, 5, 340.0, 0.20, 0.00025, 0.4, 0.020);
    uint p6 = network::net_add_pipe(net, 2, 5, 360.0, 0.20, 0.00020, 0.4, 0.030);
    // Check node balances:
    // n0: -0.180 - 0.120 = -0.300 (supply +0.300)
    // n1: +0.180 - 0.045 - 0.085 = +0.050
    // n2: +0.045 + 0.040 - 0.030 = +0.055? Wait: let's fix demands to match exact sum:
    // n2: +0.045 + 0.040 - 0.030 = +0.055 -> set n2 demand = 0.055, n3 = 0.120 - 0.040 = 0.080, n4 = 0.085 - 0.020 = 0.065, n5 = 0.020 + 0.030 = 0.050
    // Total demand = 0.050 + 0.055 + 0.080 + 0.065 + 0.050 = 0.300!
    net.nodes[2].demand = 0.055;
    net.nodes[3].demand = 0.080;
    net.nodes[4].demand = 0.065;
    net.nodes[5].demand = 0.050;

    uint l0 = network::net_add_loop(net);
    network::net_loop_push(net, l0, p0,  1.0);
    network::net_loop_push(net, l0, p1,  1.0);
    network::net_loop_push(net, l0, p2, -1.0);
    network::net_loop_push(net, l0, p3, -1.0);

    uint l1 = network::net_add_loop(net);
    network::net_loop_push(net, l1, p4,  1.0);
    network::net_loop_push(net, l1, p5,  1.0);
    network::net_loop_push(net, l1, p6, -1.0);
    network::net_loop_push(net, l1, p1, -1.0);
}

// Scenario 2: Procedural NxN municipal grid water network with valid initial spanning tree + loop circulation
fn void build_grid_network(PipeNetwork* net, uint rows, uint cols, ulong seed, bool fire_flow) {
    network::net_reset(net);
    ulong rng = seed;

    // Create rows x cols nodes
    double[network::MAX_NODES] dem;
    double total_dem = 0.0;
    for (uint r = 0; r < rows; r++) {
        for (uint c = 0; c < cols; c++) {
            uint idx = r * cols + c;
            double elev = 35.0 + (double)(rows - 1 - r) * 1.4 + (double)(math_util::splitmix64(&rng) % 40) * 0.05;
            double d = 0.008 + (double)(math_util::splitmix64(&rng) % 100) * 0.00018;
            if (fire_flow && r == rows - 1 && c == cols - 1) {
                d += 0.085; // hydrant fire-flow demand spike at far corner
            }
            if (idx == 0) d = 0.0;
            dem[idx] = d;
            total_dem += d;
            network::net_add_node(net, elev, d, idx == 0, 88.0);
        }
    }
    net.nodes[0].demand = -total_dem;

    // Horizontal pipes h_pipe[r][c] connecting (r,c) -> (r,c+1)
    // Vertical pipes v_pipe[r][c] connecting (r,c) -> (r+1,c)
    uint[64] h_pipe;
    uint[64] v_pipe;

    // Compute exact mass-balanced initial flow on a comb spanning tree:
    // Row 0 horizontal pipes feed columns c, and vertical pipes feed rows downward!
    double[8] col_load;
    for (uint c = 0; c < cols; c++) col_load[c] = 0.0;
    for (uint r = 0; r < rows; r++) {
        for (uint c = 0; c < cols; c++) {
            col_load[c] += dem[r * cols + c];
        }
    }

    for (uint r = 0; r < rows; r++) {
        for (uint c = 0; c < cols - 1; c++) {
            double q0 = 0.0;
            if (r == 0) {
                for (uint k = c + 1; k < cols; k++) q0 += col_load[k];
            }
            double len = 180.0 + (double)(math_util::splitmix64(&rng) % 120);
            double diam = (r == 0) ? 0.35 : (0.20 + (double)(math_util::splitmix64(&rng) % 3) * 0.05);
            double rough = 0.00012 + (double)(math_util::splitmix64(&rng) % 15) * 0.00001;
            double mk = 0.3 + (double)(math_util::splitmix64(&rng) % 5) * 0.2;
            uint u = r * cols + c;
            uint v = r * cols + c + 1;
            h_pipe[r * cols + c] = network::net_add_pipe(net, u, v, len, diam, rough, mk, q0);
        }
    }

    for (uint r = 0; r < rows - 1; r++) {
        for (uint c = 0; c < cols; c++) {
            double q0 = 0.0;
            for (uint rr = r + 1; rr < rows; rr++) {
                q0 += dem[rr * cols + c];
            }
            double len = 160.0 + (double)(math_util::splitmix64(&rng) % 110);
            double diam = (c == 0) ? 0.35 : (0.18 + (double)(math_util::splitmix64(&rng) % 3) * 0.04);
            double rough = 0.00012 + (double)(math_util::splitmix64(&rng) % 15) * 0.00001;
            double mk = 0.3 + (double)(math_util::splitmix64(&rng) % 5) * 0.2;
            uint u = r * cols + c;
            uint v = (r + 1) * cols + c;
            v_pipe[r * cols + c] = network::net_add_pipe(net, u, v, len, diam, rough, mk, q0);
        }
    }

    // Create (rows-1) x (cols-1) fundamental cell loops
    for (uint r = 0; r < rows - 1; r++) {
        for (uint c = 0; c < cols - 1; c++) {
            uint lid = network::net_add_loop(net);
            // Clockwise: top h(r,c) +, right v(r,c+1) +, bottom h(r+1,c) -, left v(r,c) -
            network::net_loop_push(net, lid, h_pipe[r * cols + c], 1.0);
            network::net_loop_push(net, lid, v_pipe[r * cols + (c + 1)], 1.0);
            network::net_loop_push(net, lid, h_pipe[(r + 1) * cols + c], -1.0);
            network::net_loop_push(net, lid, v_pipe[r * cols + c], -1.0);
        }
    }
}

fn ulong hash_network_state(ulong h, PipeNetwork* net, SolveStats stats) {
    h = math_util::fnv1a64_u64(h, stats.converged ? 1 : 0);
    h = math_util::fnv1a64_u64(h, (ulong)stats.iterations);
    h = math_util::fnv1a64_f64_quant(h, stats.total_head_dissipated, 1e6);
    for (uint i = 0; i < net.num_pipes; i++) {
        h = math_util::fnv1a64_f64_quant(h, net.pipes[i].flow, 1e6);
        h = math_util::fnv1a64_f64_quant(h, net.pipes[i].friction_f, 1e6);
        h = math_util::fnv1a64_f64_quant(h, net.pipes[i].head_loss, 1e5);
    }
    for (uint i = 0; i < net.num_nodes; i++) {
        h = math_util::fnv1a64_f64_quant(h, net.nodes[i].hgl, 1e4);
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    if (!g_lut.initialized) {
        colebrook::lut_init(&g_lut);
    }

    ulong checksum = 14695981039346656037;

    // 1. Classic 2-loop benchmark
    build_two_loop_benchmark(&g_net);
    SolveStats s1 = hardy_cross::solve_network(&g_net, &g_lut, 200, 1e-9);
    if (!s1.converged || s1.max_node_mass_err > 1e-9) {
        return 0xDEAD0001;
    }
    checksum = hash_network_state(checksum, &g_net, s1);

    // 2. 6x6 municipal grid (25 closed loops, 60 pipes) - normal demand
    build_grid_network(&g_net, 6, 6, 0xA11CE5EED01, false);
    SolveStats s2 = hardy_cross::solve_network(&g_net, &g_lut, 300, 1e-8);
    if (!s2.converged || s2.max_node_mass_err > 1e-8) {
        return 0xDEAD0002;
    }
    checksum = hash_network_state(checksum, &g_net, s2);

    // 3. 6x6 municipal grid - fire-flow demand spike at far hydrant
    build_grid_network(&g_net, 6, 6, 0xA11CE5EED01, true);
    SolveStats s3 = hardy_cross::solve_network(&g_net, &g_lut, 300, 1e-8);
    if (!s3.converged || s3.max_node_mass_err > 1e-8) {
        return 0xDEAD0003;
    }
    checksum = hash_network_state(checksum, &g_net, s3);

    return checksum;
}
