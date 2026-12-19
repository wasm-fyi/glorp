use alloc::collections::BinaryHeap;
use alloc::vec;
use alloc::vec::Vec;
use core::cmp::Reverse;
use ordered_float::OrderedFloat;
use petgraph::graph::{DiGraph, EdgeIndex, NodeIndex};
use petgraph::visit::EdgeRef;
use smallvec::SmallVec;

#[derive(Clone, Copy)]
pub struct EdgeAttr {
    pub cap: f64,
    pub length: f64,
    pub total_flow: f64,
}

#[derive(Clone, Copy)]
pub struct Commodity {
    pub src: usize,
    pub dst: usize,
    pub demand: f64,
}

pub struct McfProblem {
    pub graph: DiGraph<(), EdgeAttr>,
    pub commodities: Vec<Commodity>,
}

pub struct McfSolution {
    pub primal_lambda: f64,
    pub dual_upper: f64,
    pub max_congestion: f64,
    pub phases: u32,
    pub dijkstra_calls: u32,
    pub total_scaled_flow: f64,
    pub edge_loads: Vec<f64>,
    pub verified: bool,
}

fn pow_int_inv(base: f64, exp: u32) -> f64 {
    let mut p = 1.0f64;
    let mut i = 0;
    while i < exp {
        p *= base;
        i += 1;
    }
    1.0 / p
}

/// Shortest path from `src` to `dst` using current `EdgeAttr::length` dual weights.
/// Returns `(total_dist, path_edge_indices)` or `None` if unreachable.
fn shortest_path_dijkstra(
    graph: &DiGraph<(), EdgeAttr>,
    src: usize,
    dst: usize,
    dist: &mut [f64],
    parent_node: &mut [usize],
    parent_edge: &mut [usize],
    heap: &mut BinaryHeap<Reverse<(OrderedFloat<f64>, usize)>>,
) -> Option<(f64, SmallVec<[EdgeIndex; 32]>)> {
    let n = graph.node_count();
    for i in 0..n {
        dist[i] = f64::INFINITY;
        parent_node[i] = usize::MAX;
        parent_edge[i] = usize::MAX;
    }
    heap.clear();
    dist[src] = 0.0;
    heap.push(Reverse((OrderedFloat(0.0), src)));

    while let Some(Reverse((OrderedFloat(d), u))) = heap.pop() {
        if d > dist[u] {
            continue;
        }
        if u == dst {
            break;
        }
        for edge in graph.edges(NodeIndex::new(u)) {
            let v = edge.target().index();
            let w = edge.weight().length;
            let nd = d + w;
            if nd < dist[v] {
                dist[v] = nd;
                parent_node[v] = u;
                parent_edge[v] = edge.id().index();
                heap.push(Reverse((OrderedFloat(nd), v)));
            }
        }
    }

    if !dist[dst].is_finite() {
        return None;
    }

    let mut path = SmallVec::<[EdgeIndex; 32]>::new();
    let mut cur = dst;
    while cur != src {
        let eidx = parent_edge[cur];
        if eidx == usize::MAX {
            return None;
        }
        path.push(EdgeIndex::new(eidx));
        cur = parent_node[cur];
    }
    path.reverse();
    Some((dist[dst], path))
}

/// Garg-Konemann (1+eps)-FPTAS for Maximum Concurrent Multi-Commodity Flow.
/// `inv_eps`: integer 1/eps (e.g. 4 => eps = 0.25, 5 => eps = 0.20).
pub fn solve_garg_konemann(prob: &mut McfProblem, inv_eps: u32) -> McfSolution {
    let eps = 1.0 / (inv_eps as f64);
    let n = prob.graph.node_count();
    let m = prob.graph.edge_count();
    let k_count = prob.commodities.len();

    // Initialize dual edge lengths l(e) = delta / c(e), where delta = (1+eps) * ((1+eps)*m)^(-1/eps)
    let delta = (1.0 + eps) * pow_int_inv((1.0 + eps) * (m as f64), inv_eps);
    let mut potential_d = 0.0f64;
    for e in prob.graph.edge_weights_mut() {
        e.length = delta / e.cap;
        e.total_flow = 0.0;
        potential_d += e.cap * e.length;
    }

    // Track per-commodity, per-edge flow for exact flow-conservation & capacity verification
    let mut comm_edge_flow = vec![vec![0.0f64; m]; k_count];
    let mut routed_by_comm = vec![0.0f64; k_count];

    let mut dist = vec![f64::INFINITY; n];
    let mut parent_node = vec![usize::MAX; n];
    let mut parent_edge = vec![usize::MAX; n];
    let mut heap = BinaryHeap::new();

    let mut dual_upper = f64::INFINITY;
    let mut phases: u32 = 0;
    let mut dijkstra_calls: u32 = 0;

    let max_phases: u32 = 512;
    while potential_d < 1.0 && phases < max_phases {
        phases += 1;

        // Evaluate current dual objective bound at start of phase
        let mut alpha_l = 0.0f64;
        let mut feasible_all = true;
        for c_idx in 0..k_count {
            let comm = prob.commodities[c_idx];
            dijkstra_calls += 1;
            if let Some((sp_len, _)) = shortest_path_dijkstra(
                &prob.graph,
                comm.src,
                comm.dst,
                &mut dist,
                &mut parent_node,
                &mut parent_edge,
                &mut heap,
            ) {
                alpha_l += comm.demand * sp_len;
            } else {
                feasible_all = false;
                break;
            }
        }
        if !feasible_all || alpha_l <= 0.0 {
            break;
        }
        let dual_ratio = potential_d / alpha_l;
        if dual_ratio < dual_upper {
            dual_upper = dual_ratio;
        }

        // Phase step-scaling loop over all commodities
        for c_idx in 0..k_count {
            let comm = prob.commodities[c_idx];
            let mut rem = comm.demand;

            while rem > 1e-12 && potential_d < 1.0 {
                dijkstra_calls += 1;
                let Some((_, path)) = shortest_path_dijkstra(
                    &prob.graph,
                    comm.src,
                    comm.dst,
                    &mut dist,
                    &mut parent_node,
                    &mut parent_edge,
                    &mut heap,
                ) else {
                    break;
                };

                let mut bottleneck = f64::INFINITY;
                for &eidx in &path {
                    let cap = prob.graph[eidx].cap;
                    if cap < bottleneck {
                        bottleneck = cap;
                    }
                }
                let step = if rem < bottleneck { rem } else { bottleneck };

                for &eidx in &path {
                    let ew = &mut prob.graph[eidx];
                    let old_len = ew.length;
                    let inc = eps * step / ew.cap;
                    ew.length = old_len * (1.0 + inc);
                    ew.total_flow += step;
                    potential_d += ew.cap * (ew.length - old_len);
                    comm_edge_flow[c_idx][eidx.index()] += step;
                }

                routed_by_comm[c_idx] += step;
                rem -= step;
            }

            if potential_d >= 1.0 {
                break;
            }
        }
    }

    // Scale down by max edge congestion rho = max_e (total_flow(e) / cap(e))
    let mut max_congestion = 0.0f64;
    let mut edge_loads = Vec::with_capacity(m);
    for eidx in prob.graph.edge_indices() {
        let ew = prob.graph[eidx];
        let load = ew.total_flow / ew.cap;
        if load > max_congestion {
            max_congestion = load;
        }
        edge_loads.push(load);
    }

    let scale = if max_congestion > 0.0 {
        1.0 / max_congestion
    } else {
        0.0
    };

    let mut primal_lambda = f64::INFINITY;
    for c_idx in 0..k_count {
        let ratio = (routed_by_comm[c_idx] * scale) / prob.commodities[c_idx].demand;
        if ratio < primal_lambda {
            primal_lambda = ratio;
        }
    }

    // Verify scaled flow conservation & strict capacity feasibility
    let mut total_scaled_flow = 0.0f64;
    let mut verified = primal_lambda > 0.0 && dual_upper.is_finite();

    for eidx in prob.graph.edge_indices() {
        let mut sum_k = 0.0f64;
        for c_idx in 0..k_count {
            sum_k += comm_edge_flow[c_idx][eidx.index()] * scale;
        }
        total_scaled_flow += sum_k;
        if sum_k > prob.graph[eidx].cap * (1.0 + 1e-9) {
            verified = false;
        }
    }

    for c_idx in 0..k_count {
        let comm = prob.commodities[c_idx];
        let mut net_balance = vec![0.0f64; n];
        for eidx in prob.graph.edge_indices() {
            let (u, v) = prob.graph.edge_endpoints(eidx).unwrap();
            let f = comm_edge_flow[c_idx][eidx.index()] * scale;
            net_balance[u.index()] -= f;
            net_balance[v.index()] += f;
        }
        let expected = routed_by_comm[c_idx] * scale;
        for node in 0..n {
            let diff = if node == comm.src {
                net_balance[node] + expected
            } else if node == comm.dst {
                net_balance[node] - expected
            } else {
                net_balance[node]
            };
            if diff.abs() > 1e-7 * (1.0 + expected) {
                verified = false;
            }
        }
    }

    // Check weak duality: primal_lambda <= dual_upper * (1 + 1e-9)
    if primal_lambda > dual_upper * (1.0 + 1e-7) {
        verified = false;
    }

    McfSolution {
        primal_lambda,
        dual_upper,
        max_congestion,
        phases,
        dijkstra_calls,
        total_scaled_flow,
        edge_loads,
        verified,
    }
}
