@_extern(c, "fill_bytes")
private func fillBytes(_ destination: UnsafeMutableRawPointer, _ value: Int, _ count: Int)

private func writeBytes<Storage>(_ values: inout Storage, _ byte: Int) {
    withUnsafeMutablePointer(to: &values) { pointer in
        fillBytes(UnsafeMutableRawPointer(pointer), byte, MemoryLayout<Storage>.size)
    }
}

private var v_drawing = InlineArray<384, Int>(repeating: 0)
private var v_encoded = InlineArray<480, Int>(repeating: 0)
private var v_digits = InlineArray<5, Int>(repeating: 0)

private func p_encode(_ v_length: Int) -> Int {
    var v_used = 0
    do {
        var v_offset = 0
        while (v_offset < v_length) {
            defer { v_offset += 1 }
            var v_available = (v_length - v_offset)
            var v_count = ((v_available > 4) ? 4 : v_available)
            var v_nonzero = 0
            writeBytes(&v_digits, 0)
            do {
                var v_octet = 0
                while (v_octet < 4) {
                    defer { v_octet += 1 }
                    var v_carry = ((v_octet < v_count) ? v_drawing[(v_offset + v_octet)] : 0)
                    v_nonzero += v_carry
                    do {
                        var v_digit = 4
                        while (v_digit >= 0) {
                            defer { v_digit -= 1 }
                            var v_amount = ((256 * v_digits[v_digit]) + v_carry)
                            v_digits[v_digit] = (v_amount % 85)
                            v_carry = (v_amount / 85)
                        }
                    }
                }
            }
            if ((v_nonzero == 0) && (v_count == 4)) {
                v_encoded[v_used] = 122
                v_used += 1
            } else {
                do {
                    var v_digit = 0
                    while (v_digit < (v_count + 1)) {
                        defer { v_digit += 1 }
                        v_encoded[v_used] = (33 + v_digits[v_digit])
                        v_used += 1
                    }
                }
            }
            v_offset += 3
        }
    }
    return v_used
}

@_cdecl("benchmark")
public func benchmark() -> Int {
    var v_digest = 17
    do {
        var v_page = 0
        while (v_page < 253) {
            defer { v_page += 1 }
            var v_length = (39 + (((71 * v_page) + (29 * (v_page / 7))) % 319))
            do {
                var v_pos = 0
                while (v_pos < v_length) {
                    defer { v_pos += 1 }
                    var v_word = (v_pos / 4)
                    var v_value = ((((v_word + (3 * v_page)) % 11) < 2) ? 0 : ((((19 * v_pos) + (11 * v_page)) + (31 * v_word)) % 256))
                    v_drawing[v_pos] = v_value
                }
            }
            var v_used = p_encode(v_length)
            do {
                var v_i = 0
                while (v_i < v_used) {
                    defer { v_i += 1 }
                    v_digest = ((((31 * v_digest) + v_encoded[v_i]) + (v_i % 17)) % 16777213)
                }
            }
            v_digest = (((31 * v_digest) + v_used) % 16777213)
        }
    }
    return v_digest
}
