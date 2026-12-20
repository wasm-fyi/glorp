private var v_head = InlineArray<96, Int>(repeating: 0)
private var v_from = InlineArray<192, Int>(repeating: 0)
private var v_tail = InlineArray<192, Int>(repeating: 0)
private var v_to = InlineArray<192, Int>(repeating: 0)
private var v_incoming = InlineArray<96, Int>(repeating: 0)
private var v_incomingNext = InlineArray<192, Int>(repeating: 0)
private var v_stack = InlineArray<96, Int>(repeating: 0)
private var v_work = InlineArray<96, Int>(repeating: 0)
private var v_seen = InlineArray<96, Int>(repeating: 0)
private var v_order = InlineArray<96, Int>(repeating: 0)
private var v_rank = InlineArray<96, Int>(repeating: 0)
private var v_dominator = InlineArray<96, Int>(repeating: 0)
private var v_frontier = InlineArray<9216, Int>(repeating: 0)

private func p_link(_ v_index: Int, _ v_source: Int, _ v_target: Int) -> Void {
    v_from[v_index] = v_source
    v_to[v_index] = v_target
    v_tail[v_index] = v_head[v_source]
    v_head[v_source] = v_index
    v_incomingNext[v_index] = v_incoming[v_target]
    v_incoming[v_target] = v_index
}

private func p_intersect(_ a_a: Int, _ a_b: Int) -> Int {
    var v_a = a_a
    var v_b = a_b
    while (v_a != v_b) {
        while (v_rank[v_a] > v_rank[v_b]) {
            v_a = v_dominator[v_a]
        }
        while (v_rank[v_b] > v_rank[v_a]) {
            v_b = v_dominator[v_b]
        }
    }
    return v_a
}

private func p_benchmark() -> Int {
    var v_digest = 17
    do {
        var v_code = 0
        while (v_code < 36) {
            defer { v_code += 1 }
            do {
                var v_block = 0
                while (v_block < 96) {
                    defer { v_block += 1 }
                    v_head[v_block] = (-1)
                    v_incoming[v_block] = (-1)
                    v_seen[v_block] = 0
                    v_dominator[v_block] = (-1)
                }
            }
            do {
                var v_slot = 0
                while (v_slot < 9216) {
                    defer { v_slot += 1 }
                    v_frontier[v_slot] = 0
                }
            }
            var v_edges = 0
            do {
                var v_block = 0
                while (v_block < 95) {
                    defer { v_block += 1 }
                    p_link(v_edges, v_block, (v_block + 1))
                    v_edges += 1
                    var v_jump = (1 + ((((37 * v_block) + (19 * v_code)) + (11 * (v_block / 7))) % 95))
                    if (((v_jump != v_block) && (v_jump != (v_block + 1))) && (((v_block + v_code) % 5) != 0)) {
                        p_link(v_edges, v_block, v_jump)
                        v_edges += 1
                    }
                }
            }
            var v_depth = 0
            var v_finished = 0
            v_stack[0] = 0
            v_work[0] = v_head[0]
            v_seen[0] = 1
            while (v_depth >= 0) {
                var v_edge = v_work[v_depth]
                if (v_edge < 0) {
                    var v_block = v_stack[v_depth]
                    v_order[v_finished] = v_block
                    v_rank[v_block] = (95 - v_finished)
                    v_finished += 1
                    v_depth -= 1
                } else {
                    v_work[v_depth] = v_tail[v_edge]
                    var v_target = v_to[v_edge]
                    if (v_seen[v_target] == 0) {
                        v_seen[v_target] = 1
                        v_depth += 1
                        v_stack[v_depth] = v_target
                        v_work[v_depth] = v_head[v_target]
                    }
                }
            }
            v_dominator[0] = 0
            var v_changed = 1
            while (v_changed == 1) {
                v_changed = 0
                do {
                    var v_index = 94
                    while (v_index >= 0) {
                        defer { v_index -= 1 }
                        var v_block = v_order[v_index]
                        var v_candidate = (-1)
                        var v_edge = v_incoming[v_block]
                        while (v_edge >= 0) {
                            var v_predecessor = v_from[v_edge]
                            if (v_dominator[v_predecessor] >= 0) {
                                v_candidate = ((v_candidate < 0) ? v_predecessor : p_intersect(v_predecessor, v_candidate))
                            }
                            v_edge = v_incomingNext[v_edge]
                        }
                        if (v_candidate != v_dominator[v_block]) {
                            v_dominator[v_block] = v_candidate
                            v_changed = 1
                        }
                    }
                }
            }
            do {
                var v_block = 1
                while (v_block < 96) {
                    defer { v_block += 1 }
                    var v_edge = v_incoming[v_block]
                    if (v_incomingNext[v_edge] >= 0) {
                        while (v_edge >= 0) {
                            var v_runner = v_from[v_edge]
                            while (v_runner != v_dominator[v_block]) {
                                v_frontier[((96 * v_runner) + v_block)] = 1
                                v_runner = v_dominator[v_runner]
                            }
                            v_edge = v_incomingNext[v_edge]
                        }
                    }
                }
            }
            do {
                var v_block = 0
                while (v_block < 96) {
                    defer { v_block += 1 }
                    v_digest = ((((31 * v_digest) + v_dominator[v_block]) + v_block) % 16777213)
                    do {
                        var v_join = 0
                        while (v_join < 96) {
                            defer { v_join += 1 }
                            if (v_frontier[((96 * v_block) + v_join)] != 0) {
                                v_digest = ((((31 * v_digest) + (v_join * 3)) + 7) % 16777213)
                            }
                        }
                    }
                }
            }
        }
    }
    return v_digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: p_benchmark())
}
