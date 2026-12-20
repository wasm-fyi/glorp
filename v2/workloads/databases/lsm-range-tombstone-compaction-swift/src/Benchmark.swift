@_extern(c, "fill_bytes")
private func fillBytes(_ destination: UnsafeMutableRawPointer, _ value: Int, _ count: Int)

private func writeBytes<Storage>(_ values: inout Storage, _ byte: Int) {
    withUnsafeMutablePointer(to: &values) { pointer in
        fillBytes(UnsafeMutableRawPointer(pointer), byte, MemoryLayout<Storage>.size)
    }
}

private var v_sequence = InlineArray<1536, Int>(repeating: 0)
private var v_payload = InlineArray<1536, Int>(repeating: 0)
private var v_keyDeletion = InlineArray<1536, Int>(repeating: 0)
private var v_rangeStart = InlineArray<97, Int>(repeating: 0)
private var v_rangeEnd = InlineArray<97, Int>(repeating: 0)
private var v_rangeSequence = InlineArray<97, Int>(repeating: 0)
private var v_active = InlineArray<97, Int>(repeating: 0)

@_cdecl("benchmark")
public func benchmark() -> Int {
    var v_digest = 17
    do {
        var v_store = 0
        while (v_store < 59) {
            defer { v_store += 1 }
            writeBytes(&v_sequence, 0)
            writeBytes(&v_payload, 0)
            writeBytes(&v_keyDeletion, 0)
            do {
                var v_row = 0
                while (v_row < 3590) {
                    defer { v_row += 1 }
                    var v_key = ((((v_row * 301) + ((v_row / 23) * 69)) + (v_store * 37)) % 1536)
                    var v_version = ((1 + (v_row * 3)) + ((v_row + v_store) % 3))
                    if (((v_row + (v_store * 7)) % 11) == 0) {
                        v_keyDeletion[v_key] = v_version
                    } else {
                        v_sequence[v_key] = v_version
                        v_payload[v_key] = ((((v_row * 97) + (v_key * 43)) + (v_store * 71)) % 65521)
                    }
                }
            }
            do {
                var v_row = 0
                while (v_row < 97) {
                    defer { v_row += 1 }
                    var v_first = ((((v_row * 47) + ((v_row * v_row) * 19)) + (v_store * 17)) % 1536)
                    var v_end = ((v_first + 1) + (((v_row * 173) + (v_store * 13)) % 87))
                    var v_version = (1 + (((113 * v_row) + (791 * v_store)) % 10719))
                    var v_slot = v_row
                    while ((v_slot > 0) && (v_rangeStart[(v_slot - 1)] > v_first)) {
                        v_rangeStart[v_slot] = v_rangeStart[(v_slot - 1)]
                        v_rangeEnd[v_slot] = v_rangeEnd[(v_slot - 1)]
                        v_rangeSequence[v_slot] = v_rangeSequence[(v_slot - 1)]
                        v_slot -= 1
                    }
                    v_rangeStart[v_slot] = v_first
                    v_rangeEnd[v_slot] = v_end
                    v_rangeSequence[v_slot] = v_version
                }
            }
            var v_cursor = 0
            var v_outstanding = 0
            var v_remaining = 0
            do {
                var v_key = 0
                while (v_key < 1536) {
                    defer { v_key += 1 }
                    while ((v_cursor < 97) && (v_rangeStart[v_cursor] <= v_key)) {
                        v_active[v_outstanding] = v_cursor
                        v_cursor += 1
                        v_outstanding += 1
                    }
                    var v_threshold = v_keyDeletion[v_key]
                    var v_keeping = 0
                    do {
                        var v_item = 0
                        while (v_item < v_outstanding) {
                            defer { v_item += 1 }
                            var v_span = v_active[v_item]
                            if (v_key < v_rangeEnd[v_span]) {
                                v_active[v_keeping] = v_span
                                v_keeping += 1
                                if (v_rangeSequence[v_span] > v_threshold) {
                                    v_threshold = v_rangeSequence[v_span]
                                }
                            }
                        }
                    }
                    v_outstanding = v_keeping
                    if (v_sequence[v_key] > v_threshold) {
                        v_remaining += 1
                        v_digest = (((((v_digest * 31) + (v_key * 23)) + v_payload[v_key]) + v_sequence[v_key]) % 16777213)
                    }
                }
            }
            v_digest = (((v_digest * 31) + v_remaining) % 16777213)
        }
    }
    return v_digest
}
