@_extern(c, "compact_page_record")
private func compactPageRecord(
    _ destination: UnsafeMutableRawPointer, _ source: UnsafeRawPointer, _ bytes: Int
)

private func relocateRecord(from: Int, to: Int, count: Int) {
    withUnsafeMutablePointer(to: &v_page) { storage in
        let page = UnsafeMutableRawPointer(storage)
        let stride = MemoryLayout<Int>.stride
        compactPageRecord(page.advanced(by: to * stride), page.advanced(by: from * stride), count * stride)
    }
}

private var v_page = InlineArray<8192, Int>(repeating: 0)
private var v_offset = InlineArray<143, Int>(repeating: 0)
private var v_length = InlineArray<143, Int>(repeating: 0)

@_cdecl("benchmark")
public func benchmark() -> Int {
    var v_digest = 17
    do {
        var v_transaction = 0
        while (v_transaction < 107) {
            defer { v_transaction += 1 }
            var v_cursor = 0
            do {
                var v_slot = 0
                while (v_slot < 143) {
                    defer { v_slot += 1 }
                    var v_bytes = (8 + ((((37 * v_slot) + (13 * v_transaction)) + (v_slot / 11)) % 47))
                    v_offset[v_slot] = v_cursor
                    v_length[v_slot] = v_bytes
                    do {
                        var v_i = 0
                        while (v_i < v_bytes) {
                            defer { v_i += 1 }
                            v_page[v_cursor] = (((((17 * v_slot) + (29 * v_i)) + (59 * v_transaction)) + (v_i * v_slot)) % 251)
                            v_cursor += 1
                        }
                    }
                }
            }
            do {
                var v_slot = 0
                while (v_slot < 143) {
                    defer { v_slot += 1 }
                    if (((((v_slot * 37) + (v_transaction * 11)) + (v_slot / 7)) % 59) < 17) {
                        v_length[v_slot] = 0
                    }
                }
            }
            var v_next = 0
            do {
                var v_slot = 0
                while (v_slot < 143) {
                    defer { v_slot += 1 }
                    var v_bytes = v_length[v_slot]
                    if (v_bytes == 0) {
                        continue
                    }
                    var v_from = v_offset[v_slot]
                    relocateRecord(from: v_from, to: v_next, count: v_bytes)
                    v_offset[v_slot] = v_next
                    v_next += v_bytes
                }
            }
            do {
                var v_slot = 0
                while (v_slot < 143) {
                    defer { v_slot += 1 }
                    if (v_length[v_slot] > 0) {
                        v_digest = (((((31 * v_digest) + v_slot) + (11 * v_offset[v_slot])) + v_length[v_slot]) % 16777213)
                    }
                }
            }
            do {
                var v_i = 0
                while (v_i < v_next) {
                    defer { v_i += 1 }
                    v_digest = ((((31 * v_digest) + v_page[v_i]) + (v_i % 97)) % 16777213)
                }
            }
        }
    }
    return v_digest
}
