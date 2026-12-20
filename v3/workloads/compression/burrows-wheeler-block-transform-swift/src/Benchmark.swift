private var v_text = InlineArray<512, Int>(repeating: 0)
private var v_rows = InlineArray<512, Int>(repeating: 0)
private var v_temporary = InlineArray<512, Int>(repeating: 0)
private var v_classes = InlineArray<512, Int>(repeating: 0)
private var v_nextClass = InlineArray<512, Int>(repeating: 0)
private var v_counts = InlineArray<512, Int>(repeating: 0)
private var v_column = InlineArray<512, Int>(repeating: 0)
private var v_mapping = InlineArray<512, Int>(repeating: 0)

private func p_offsets(_ v_size: Int) -> Void {
    var v_previous = 0
    do {
        var v_i = 0
        while (v_i < v_size) {
            defer { v_i += 1 }
            var v_old = v_counts[v_i]
            v_counts[v_i] = v_previous
            v_previous += v_old
        }
    }
}

private func p_transform(_ v_length: Int) -> Int {
    do {
        var v_shift = 0
        while (v_shift < v_length) {
            defer { v_shift += 1 }
            v_classes[v_shift] = v_text[v_shift]
        }
    }
    var v_bound = 128
    var v_width = 1
    while (v_width < v_length) {
        do {
            var v_i = 0
            while (v_i < v_bound) {
                defer { v_i += 1 }
                v_counts[v_i] = 0
            }
        }
        do {
            var v_i = 0
            while (v_i < v_length) {
                defer { v_i += 1 }
                v_counts[v_classes[((v_i + v_width) % v_length)]] += 1
            }
        }
        p_offsets(v_bound)
        do {
            var v_i = 0
            while (v_i < v_length) {
                defer { v_i += 1 }
                var v_key = v_classes[((v_i + v_width) % v_length)]
                v_temporary[v_counts[v_key]] = v_i
                v_counts[v_key] += 1
            }
        }
        do {
            var v_i = 0
            while (v_i < v_bound) {
                defer { v_i += 1 }
                v_counts[v_i] = 0
            }
        }
        do {
            var v_i = 0
            while (v_i < v_length) {
                defer { v_i += 1 }
                v_counts[v_classes[v_temporary[v_i]]] += 1
            }
        }
        p_offsets(v_bound)
        do {
            var v_i = 0
            while (v_i < v_length) {
                defer { v_i += 1 }
                var v_row = v_temporary[v_i]
                var v_key = v_classes[v_row]
                v_rows[v_counts[v_key]] = v_row
                v_counts[v_key] += 1
            }
        }
        var v_group = 0
        v_nextClass[v_rows[0]] = v_group
        do {
            var v_i = 1
            while (v_i < v_length) {
                defer { v_i += 1 }
                var v_a = v_rows[(v_i - 1)]
                var v_b = v_rows[v_i]
                if ((v_classes[v_a] != v_classes[v_b]) || (v_classes[((v_a + v_width) % v_length)] != v_classes[((v_b + v_width) % v_length)])) {
                    v_group += 1
                }
                v_nextClass[v_b] = v_group
            }
        }
        v_bound = (v_group + 1)
        do {
            var v_i = 0
            while (v_i < v_length) {
                defer { v_i += 1 }
                v_classes[v_i] = v_nextClass[v_i]
            }
        }
        v_width *= 2
    }
    var v_origin = (-1)
    do {
        var v_row = 0
        while (v_row < v_length) {
            defer { v_row += 1 }
            var v_shift = v_rows[v_row]
            v_column[v_row] = v_text[(((v_shift + v_length) - 1) % v_length)]
            if (v_shift == 0) {
                v_origin = v_row
            }
        }
    }
    return v_origin
}

private func p_invert(_ v_length: Int, _ v_origin: Int) -> Bool {
    do {
        var v_letter = 0
        while (v_letter < 128) {
            defer { v_letter += 1 }
            v_counts[v_letter] = 0
        }
    }
    do {
        var v_i = 0
        while (v_i < v_length) {
            defer { v_i += 1 }
            v_counts[v_column[v_i]] += 1
        }
    }
    p_offsets(128)
    do {
        var v_i = 0
        while (v_i < v_length) {
            defer { v_i += 1 }
            var v_letter = v_column[v_i]
            v_mapping[v_i] = v_counts[v_letter]
            v_counts[v_letter] += 1
        }
    }
    var v_row = v_origin
    do {
        var v_pos = (v_length - 1)
        while (v_pos >= 0) {
            defer { v_pos -= 1 }
            if (v_text[v_pos] != v_column[v_row]) {
                return false
            }
            v_row = v_mapping[v_row]
        }
    }
    return true
}

private func p_benchmark() -> Int {
    var v_digest = 17
    do {
        var v_block = 0
        while (v_block < 211) {
            defer { v_block += 1 }
            var v_size = (257 + (((v_block * 137) + ((v_block / 7) * 71)) % 255))
            do {
                var v_offset = 0
                while (v_offset < (v_size - 1)) {
                    defer { v_offset += 1 }
                    var v_segment = (v_offset / 31)
                    v_text[v_offset] = (21 + ((((v_segment * 29) + (v_block * 37)) + ((v_offset % 31) * (1 + (v_segment % 5)))) % 97))
                }
            }
            v_text[(v_size - 1)] = 0
            var v_origin = p_transform(v_size)
            if ((v_origin < 0) || (!p_invert(v_size, v_origin))) {
                return (-1)
            }
            v_digest = p_modFold(v_digest, v_origin)
            do {
                var v_i = 0
                while (v_i < v_size) {
                    defer { v_i += 1 }
                    v_digest = p_modFold(v_digest, (v_column[v_i] + (v_i % 17)))
                }
            }
        }
    }
    return v_digest
}

private func p_modFold(_ v_digest: Int, _ v_value: Int) -> Int {
    return (((31 * v_digest) + v_value) % 16777213)
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: p_benchmark())
}
