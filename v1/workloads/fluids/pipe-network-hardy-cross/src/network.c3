module network;

import math_util;

const usz MAX_NODES = 64;
const usz MAX_PIPES = 128;
const usz MAX_LOOPS = 48;
const usz MAX_LOOP_EDGES = 16;

const double GRAVITY = 9.80665;
const double KINEMATIC_VISC = 1.004e-6; // water at 20 C (m^2/s)

struct Node {
    double elevation;   // m
    double demand;      // m^3/s (+ outflow demand, - supply inflow)
    double fixed_head;  // m (for reservoir nodes)
    double hgl;         // computed hydraulic grade line (m)
    bool is_reservoir;
}

struct Pipe {
    uint from_node;
    uint to_node;
    double length;      // m
    double diameter;    // m
    double roughness;   // m (absolute roughness epsilon)
    double minor_k;     // minor loss coefficient sum
    double flow;        // m^3/s (signed from -> to)
    double friction_f;  // current Darcy-Weisbach friction factor
    double head_loss;   // signed head loss from -> to (m)
}

struct LoopIncidence {
    uint count;
    uint[MAX_LOOP_EDGES] pipe_idx;
    double[MAX_LOOP_EDGES] sign; // +1.0 if pipe direction matches clockwise loop, -1.0 otherwise
}

struct PipeNetwork {
    uint num_nodes;
    uint num_pipes;
    uint num_loops;
    Node[MAX_NODES] nodes;
    Pipe[MAX_PIPES] pipes;
    LoopIncidence[MAX_LOOPS] loops;
}

fn void net_reset(PipeNetwork* net) {
    net.num_nodes = 0;
    net.num_pipes = 0;
    net.num_loops = 0;
    for (usz i = 0; i < MAX_NODES; i++) {
        net.nodes[i] = (Node) { 0.0, 0.0, 0.0, 0.0, false };
    }
    for (usz i = 0; i < MAX_PIPES; i++) {
        net.pipes[i] = (Pipe) { 0, 0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.02, 0.0 };
    }
    for (usz i = 0; i < MAX_LOOPS; i++) {
        net.loops[i].count = 0;
    }
}

fn uint net_add_node(PipeNetwork* net, double elev, double demand, bool is_res, double head) {
    uint id = net.num_nodes;
    net.nodes[id] = (Node) { elev, demand, head, is_res ? head : elev, is_res };
    net.num_nodes++;
    return id;
}

fn uint net_add_pipe(PipeNetwork* net, uint u, uint v, double len, double diam, double rough, double minor_k, double q0) {
    uint id = net.num_pipes;
    net.pipes[id] = (Pipe) { u, v, len, diam, rough, minor_k, q0, 0.02, 0.0 };
    net.num_pipes++;
    return id;
}

fn uint net_add_loop(PipeNetwork* net) {
    uint id = net.num_loops;
    net.loops[id].count = 0;
    net.num_loops++;
    return id;
}

fn void net_loop_push(PipeNetwork* net, uint loop_id, uint pipe_id, double sign) {
    LoopIncidence* lp = &net.loops[loop_id];
    lp.pipe_idx[lp.count] = pipe_id;
    lp.sign[lp.count] = sign;
    lp.count++;
}
