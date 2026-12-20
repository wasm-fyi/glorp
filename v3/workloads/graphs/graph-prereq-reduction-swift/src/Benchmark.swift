private var v_direct = InlineArray<1024, Int>(repeating: 0)
private var v_closure = InlineArray<1024, Int>(repeating: 0)

private func p_benchmark() -> Int {
    var v_digest = 17
    do {
        var v_plan = 0
        while (v_plan < 371) {
            defer { v_plan += 1 }
            do {
                var v_source = 0
                while (v_source < 32) {
                    defer { v_source += 1 }
                    do {
                        var v_target = 0
                        while (v_target < 32) {
                            defer { v_target += 1 }
                            var v_relationship = ((v_target > v_source) && ((((((v_source * 13) + (v_target * 19)) + (v_plan * 41)) + (v_source * v_target)) % 83) < (8 + (v_plan % 23))))
                            v_direct[((v_source * 32) + v_target)] = (v_relationship ? 1 : 0)
                            v_closure[((v_source * 32) + v_target)] = v_direct[((v_source * 32) + v_target)]
                        }
                    }
                }
            }
            do {
                var v_update = 30
                while (v_update >= 0) {
                    defer { v_update -= 1 }
                    do {
                        var v_child = (v_update + 1)
                        while (v_child < 32) {
                            defer { v_child += 1 }
                            if (v_direct[((v_update * 32) + v_child)] != 0) {
                                do {
                                    var v_descendant = (v_child + 1)
                                    while (v_descendant < 32) {
                                        defer { v_descendant += 1 }
                                        if (v_closure[((v_child * 32) + v_descendant)] != 0) {
                                            v_closure[((v_update * 32) + v_descendant)] = 1
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            do {
                var v_step = 0
                while (v_step < 32) {
                    defer { v_step += 1 }
                    do {
                        var v_dependency = (v_step + 1)
                        while (v_dependency < 32) {
                            defer { v_dependency += 1 }
                            if (v_direct[((v_step * 32) + v_dependency)] == 0) {
                                continue
                            }
                            var v_covered = false
                            do {
                                var v_child = (v_step + 1)
                                while (v_child < v_dependency) {
                                    defer { v_child += 1 }
                                    if ((v_direct[((v_step * 32) + v_child)] != 0) && (v_closure[((v_child * 32) + v_dependency)] != 0)) {
                                        v_covered = true
                                        break
                                    }
                                }
                            }
                            if (!v_covered) {
                                v_digest = ((((v_digest * 31) + (11 * v_step)) + (17 * v_dependency)) % 16777213)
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
