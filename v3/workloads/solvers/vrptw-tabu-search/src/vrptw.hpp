#pragma once

#include <stdint.h>
#include <stddef.h>
#include "glorp_shim.h"

extern "C" double vrp_eh_check_stop(int32_t load, int32_t cap, double arrival, double due, int32_t cust);

static constexpr int32_t VRPTW_MAX_NODES = 80;   /* depot (0) + up to 79 customers */
static constexpr int32_t VRPTW_MAX_ROUTES = 32;

struct Customer {
    double x;
    double y;
    int32_t demand;
    double ready;
    double due;
    double service;
};

struct VrpInstance {
    int32_t n_nodes;     /* total nodes including depot 0 */
    int32_t capacity;
    Customer nodes[VRPTW_MAX_NODES];
    double dist[VRPTW_MAX_NODES * VRPTW_MAX_NODES];
};

struct Route {
    int32_t len;                           /* number of customers (excluding depot endpoints) */
    int32_t cust[VRPTW_MAX_NODES];         /* customer indices in [1 .. n_nodes-1] */
    int32_t load;
    double distance;
    double start_time[VRPTW_MAX_NODES];    /* service start time at cust[k] */
    double push_slack[VRPTW_MAX_NODES];    /* forward time-window slack from k to depot */
    double depot_return;
};

struct VrpSolution {
    int32_t n_routes;
    Route routes[VRPTW_MAX_ROUTES];
    double total_distance;
    int32_t active_vehicles;
};

struct TabuStats {
    int32_t initial_vehicles;
    double initial_distance;
    int32_t final_vehicles;
    double final_distance;
    int32_t iterations;
    int32_t moves_applied;
    int32_t diversifications;
    int32_t eh_rejections;
};

/* Instance builders & Solomon I1 initial feasible constructor */
void build_solomon_instance(int32_t kind, uint64_t seed, VrpInstance *inst);
void build_solomon_i1_initial(const VrpInstance *inst, VrpSolution *sol);

/* Route push-forward time-window tracker & feasibility verification */
bool recompute_route(const VrpInstance *inst, Route *r, int32_t *eh_rejects);
bool eval_route_seq(const VrpInstance *inst, const int32_t *seq, int32_t len,
                    double *dist_out, int32_t *load_out);
void recompute_solution_totals(VrpSolution *sol);
bool verify_vrp_solution(const VrpInstance *inst, const VrpSolution *sol);
uint64_t hash_vrp_solution(const VrpSolution *sol);

/* Neighborhood search (Relocate, Exchange, 2-opt* Cross-Exchange) */
enum MoveKind { MOVE_NONE = 0, MOVE_RELOCATE = 1, MOVE_EXCHANGE = 2, MOVE_CROSS2OPT = 3 };

struct TabuMove {
    MoveKind kind;
    int32_t r1, p1;
    int32_t r2, p2;
    int32_t c1, c2;
    double delta_cost;
};

TabuMove find_best_neighbor(
    const VrpInstance *inst,
    const VrpSolution *sol,
    const int32_t *tabu_until, /* [VRPTW_MAX_NODES * VRPTW_MAX_ROUTES] */
    int32_t cur_iter,
    double best_obj,
    int32_t *eh_rejects
);
void apply_move(const VrpInstance *inst, VrpSolution *sol, const TabuMove &mv, int32_t *eh_rejects);

/* Reactive Tabu Search solver */
void solve_vrptw_reactive_tabu(const VrpInstance *inst, int32_t max_iters, uint64_t seed,
                               VrpSolution *best_sol, TabuStats *stats);
