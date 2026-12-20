@_extern(c, "fill_buffer")
private func fillRawBuffer(_ destination: UnsafeMutableRawPointer, _ byte: Int, _ bytes: Int)

private func resetPrefix<let Capacity: Int>(
    _ buffer: inout InlineArray<Capacity, Int>, to byte: Int, count: Int
) {
    withUnsafeMutablePointer(to: &buffer) { pointer in
        fillRawBuffer(UnsafeMutableRawPointer(pointer), byte, count * MemoryLayout<Int>.stride)
    }
}

private var v_aOffset = InlineArray<45, Int>(repeating: 0)
private var v_aColumn = InlineArray<2508, Int>(repeating: 0)
private var v_aValue = InlineArray<2508, Int>(repeating: 0)
private var v_bOffset = InlineArray<58, Int>(repeating: 0)
private var v_bColumn = InlineArray<2793, Int>(repeating: 0)
private var v_bValue = InlineArray<2793, Int>(repeating: 0)
private var v_accum = InlineArray<49, Int>(repeating: 0)
private var v_stamp = InlineArray<49, Int>(repeating: 0)

@_cdecl("benchmark")
public func benchmark() -> Int {
    var v_digest = 17
    do {
        var v_epoch = 0
        while (v_epoch < 71) {
            defer { v_epoch += 1 }
            var v_filled = 0
            do {
                var v_row = 0
                while (v_row < 44) {
                    defer { v_row += 1 }
                    v_aOffset[v_row] = v_filled
                    do {
                        var v_col = 0
                        while (v_col < 57) {
                            defer { v_col += 1 }
                            var v_gate = (((((37 * v_row) + (19 * v_col)) + (11 * v_epoch)) + (v_row * v_col)) % 53)
                            if (v_gate < 13) {
                                v_aColumn[v_filled] = v_col
                                v_aValue[v_filled] = (((((31 * v_row) + (61 * v_col)) + (17 * v_epoch)) % 25) - 12)
                                v_filled += 1
                            }
                        }
                    }
                }
            }
            v_aOffset[44] = v_filled
            v_filled = 0
            do {
                var v_row = 0
                while (v_row < 57) {
                    defer { v_row += 1 }
                    v_bOffset[v_row] = v_filled
                    do {
                        var v_col = 0
                        while (v_col < 49) {
                            defer { v_col += 1 }
                            var v_gate = (((((61 * v_row) + (11 * v_col)) + (17 * v_epoch)) + (v_row * v_col)) % 67)
                            if (v_gate < 15) {
                                v_bColumn[v_filled] = v_col
                                v_bValue[v_filled] = (((((13 * v_row) + (29 * v_col)) + (37 * v_epoch)) % 31) - 15)
                                v_filled += 1
                            }
                        }
                    }
                }
            }
            v_bOffset[57] = v_filled
            resetPrefix(&v_stamp, to: 255, count: 49)
            do {
                var v_row = 0
                while (v_row < 44) {
                    defer { v_row += 1 }
                    do {
                        var v_p = v_aOffset[v_row]
                        while (v_p < v_aOffset[(v_row + 1)]) {
                            defer { v_p += 1 }
                            var v_inner = v_aColumn[v_p]
                            do {
                                var v_q = v_bOffset[v_inner]
                                while (v_q < v_bOffset[(v_inner + 1)]) {
                                    defer { v_q += 1 }
                                    var v_column = v_bColumn[v_q]
                                    if (v_stamp[v_column] != v_row) {
                                        v_stamp[v_column] = v_row
                                        v_accum[v_column] = 0
                                    }
                                    v_accum[v_column] += (v_aValue[v_p] * v_bValue[v_q])
                                }
                            }
                        }
                    }
                    var v_count = 0
                    do {
                        var v_col = 0
                        while (v_col < 49) {
                            defer { v_col += 1 }
                            if ((v_stamp[v_col] == v_row) && (v_accum[v_col] != 0)) {
                                v_count += 1
                                v_digest = (((((31 * v_digest) + 60001) + v_accum[v_col]) + (31 * v_col)) % 16777213)
                            }
                        }
                    }
                    v_digest = ((((31 * v_digest) + v_count) + (7 * v_row)) % 16777213)
                }
            }
        }
    }
    return v_digest
}
