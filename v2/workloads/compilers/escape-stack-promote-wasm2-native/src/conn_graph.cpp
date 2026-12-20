#include "conn_graph.hpp"

namespace escape {

void ConnectionGraph::reset(const Procedure &proc) {
    num_nodes_ = 0;
    num_allocs_ = 0;
    num_edges_ = 0;
    for (int32_t i = 0; i < kMaxVars; i++) var_node_[i] = -1;

    global_node_ = add_node(NodeKind::GlobalPhantom, EscapeState::GlobalEscape, -1, 0);
    for (int32_t v = 0; v < proc.num_vars; v++) {
        EscapeState init = (v < proc.num_args) ? EscapeState::ArgEscape : EscapeState::NoEscape;
        NodeKind k = (v < proc.num_args) ? NodeKind::ArgPhantom : NodeKind::Local;
        var_node_[v] = add_node(k, init, -1, 0);
    }
}

int32_t ConnectionGraph::add_node(NodeKind kind, EscapeState init, int32_t inst_idx, int32_t field_idx) {
    if (num_nodes_ >= kMaxNodes) return num_nodes_ - 1;
    int32_t id = num_nodes_++;
    CGNode &n = nodes_[id];
    n = CGNode{};
    n.kind = kind;
    n.state = init;
    n.inst_idx = inst_idx;
    n.field_idx = field_idx;
    return id;
}

void ConnectionGraph::add_deferred(int32_t from, int32_t to) {
    if (from < 0 || to < 0 || from == to) return;
    for (int32_t i = 0; i < num_edges_; i++) {
        if (edges_[i].from == from && edges_[i].to == to && edges_[i].is_deferred) return;
    }
    if (num_edges_ < kMaxEdges) {
        edges_[num_edges_++] = Edge{from, to, true};
    }
}

int32_t ConnectionGraph::get_or_create_field(int32_t alloc_node, int32_t field_idx) {
    if (field_idx < 0 || field_idx >= kMaxFields) field_idx = 0;
    int32_t fn = nodes_[alloc_node].field_nodes[field_idx];
    if (fn >= 0) return fn;
    fn = add_node(NodeKind::Field, EscapeState::NoEscape, nodes_[alloc_node].inst_idx, field_idx);
    nodes_[alloc_node].field_nodes[field_idx] = fn;
    return fn;
}

void ConnectionGraph::build(const Procedure &proc) {
    reset(proc);

    // Pass 1: allocate object nodes and build direct PointsTo + Deferred edges
    for (int32_t i = 0; i < proc.num_insts; i++) {
        const Instruction &ins = proc.insts[i];
        switch (ins.op) {
            case OpCode::Alloc: {
                if (num_allocs_ < 64) {
                    int32_t aid = num_allocs_++;
                    int32_t anode = add_node(NodeKind::Alloc, EscapeState::NoEscape, i, 0);
                    alloc_nodes_[aid] = anode;
                    if (ins.dst >= 0 && ins.dst < proc.num_vars) {
                        nodes_[var_node_[ins.dst]].pts_lo |= (uint64_t{1} << aid);
                    }
                }
                break;
            }
            case OpCode::Copy:
                if (ins.dst >= 0 && ins.src1 >= 0) {
                    add_deferred(var_node_[ins.dst], var_node_[ins.src1]);
                }
                break;
            case OpCode::Phi:
                if (ins.dst >= 0) {
                    if (ins.src1 >= 0) add_deferred(var_node_[ins.dst], var_node_[ins.src1]);
                    if (ins.src2 >= 0) add_deferred(var_node_[ins.dst], var_node_[ins.src2]);
                    // Mark objects flowing through phis as aliased (ineligible for scalar replacement)
                    nodes_[var_node_[ins.dst]].aliased = true;
                }
                break;
            case OpCode::GlobalStore:
                if (ins.src1 >= 0) {
                    add_deferred(global_node_, var_node_[ins.src1]);
                }
                break;
            case OpCode::ReturnPtr:
                if (ins.src1 >= 0) {
                    nodes_[var_node_[ins.src1]].state =
                        join_escape(nodes_[var_node_[ins.src1]].state, EscapeState::ArgEscape);
                }
                break;
            case OpCode::CallPure:
                if (ins.src1 >= 0) {
                    nodes_[var_node_[ins.src1]].state =
                        join_escape(nodes_[var_node_[ins.src1]].state, EscapeState::ArgEscape);
                }
                if (ins.dst >= 0 && num_allocs_ < 64) {
                    int32_t aid = num_allocs_++;
                    int32_t anode = add_node(NodeKind::Alloc, EscapeState::NoEscape, i, 0);
                    alloc_nodes_[aid] = anode;
                    nodes_[var_node_[ins.dst]].pts_lo |= (uint64_t{1} << aid);
                }
                break;
            case OpCode::CallEscape:
                if (ins.src1 >= 0) {
                    add_deferred(global_node_, var_node_[ins.src1]);
                }
                break;
            default:
                break;
        }
    }

    // Pass 2: fixed-point PointsTo propagation across Deferred and FieldStore/FieldLoad edges
    bool changed = true;
    while (changed) {
        changed = false;
        for (int32_t e = 0; e < num_edges_; e++) {
            if (!edges_[e].is_deferred) continue;
            uint64_t before = nodes_[edges_[e].from].pts_lo;
            uint64_t merged = before | nodes_[edges_[e].to].pts_lo;
            if (merged != before) {
                nodes_[edges_[e].from].pts_lo = merged;
                changed = true;
            }
        }
        for (int32_t i = 0; i < proc.num_insts; i++) {
            const Instruction &ins = proc.insts[i];
            if (ins.op == OpCode::FieldStore && ins.src1 >= 0 && ins.src2 >= 0) {
                uint64_t base_pts = nodes_[var_node_[ins.src1]].pts_lo;
                uint64_t val_pts = nodes_[var_node_[ins.src2]].pts_lo;
                for (int32_t a = 0; a < num_allocs_; a++) {
                    if (base_pts & (uint64_t{1} << a)) {
                        int32_t fn = get_or_create_field(alloc_nodes_[a], ins.field);
                        uint64_t before = nodes_[fn].pts_lo;
                        if ((before | val_pts) != before) {
                            nodes_[fn].pts_lo = before | val_pts;
                            changed = true;
                        }
                    }
                }
            } else if (ins.op == OpCode::FieldLoad && ins.dst >= 0 && ins.src1 >= 0) {
                uint64_t base_pts = nodes_[var_node_[ins.src1]].pts_lo;
                int32_t dnode = var_node_[ins.dst];
                for (int32_t a = 0; a < num_allocs_; a++) {
                    if (base_pts & (uint64_t{1} << a)) {
                        int32_t fn = get_or_create_field(alloc_nodes_[a], ins.field);
                        uint64_t before = nodes_[dnode].pts_lo;
                        uint64_t fpts = nodes_[fn].pts_lo;
                        if ((before | fpts) != before) {
                            nodes_[dnode].pts_lo = before | fpts;
                            changed = true;
                        }
                    }
                }
            }
        }
    }
}

void ConnectionGraph::solve_escape() {
    // Propagate alias bit to pointed-to Alloc nodes from Phi/Copy merges
    for (int32_t n = 0; n < num_nodes_; n++) {
        if (nodes_[n].aliased) {
            for (int32_t a = 0; a < num_allocs_; a++) {
                if (nodes_[n].pts_lo & (uint64_t{1} << a)) {
                    nodes_[alloc_nodes_[a]].aliased = true;
                }
            }
        }
    }

    // Fixed-point escape state propagation along Deferred, PointsTo, and Field edges
    bool changed = true;
    while (changed) {
        changed = false;
        for (int32_t e = 0; e < num_edges_; e++) {
            EscapeState src_es = nodes_[edges_[e].from].state;
            EscapeState dst_es = nodes_[edges_[e].to].state;
            EscapeState joined = join_escape(dst_es, src_es);
            if (joined != dst_es) {
                nodes_[edges_[e].to].state = joined;
                changed = true;
            }
        }
        for (int32_t n = 0; n < num_nodes_; n++) {
            EscapeState es = nodes_[n].state;
            if (es == EscapeState::NoEscape) continue;
            uint64_t pts = nodes_[n].pts_lo;
            for (int32_t a = 0; a < num_allocs_; a++) {
                if (pts & (uint64_t{1} << a)) {
                    int32_t anode = alloc_nodes_[a];
                    EscapeState aes = join_escape(nodes_[anode].state, es);
                    if (aes != nodes_[anode].state) {
                        nodes_[anode].state = aes;
                        changed = true;
                    }
                    // Fields of escaping object escape with at least the same state
                    for (int32_t f = 0; f < kMaxFields; f++) {
                        int32_t fnode = nodes_[anode].field_nodes[f];
                        if (fnode >= 0) {
                            EscapeState fes = join_escape(nodes_[fnode].state, aes);
                            if (fes != nodes_[fnode].state) {
                                nodes_[fnode].state = fes;
                                changed = true;
                            }
                        }
                    }
                }
            }
        }
    }
}

EscapeStats ConnectionGraph::promote_and_scalar_replace(Procedure &proc) const {
    EscapeStats stats{};
    for (int32_t a = 0; a < num_allocs_; a++) {
        const CGNode &an = nodes_[alloc_nodes_[a]];
        if (an.inst_idx < 0 || proc.insts[an.inst_idx].op != OpCode::Alloc) continue;
        stats.total_allocs++;
        Instruction &ins = proc.insts[an.inst_idx];
        ins.inferred_escape = an.state;

        if (an.state == EscapeState::NoEscape) {
            if (!an.aliased && ins.size_words <= 4) {
                ins.op = OpCode::ScalarReplaced;
                stats.scalar_replaced++;
            } else {
                ins.op = OpCode::StackAlloc;
                stats.no_escape_stack++;
            }
        } else if (an.state == EscapeState::ArgEscape) {
            stats.arg_escape++;
        } else {
            stats.global_escape++;
        }
    }
    return stats;
}

} // namespace escape
