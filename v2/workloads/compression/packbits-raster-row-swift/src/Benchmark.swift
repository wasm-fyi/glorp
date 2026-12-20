// Ported from glorp’s V implementation. The reference model is in reference.py.
@_extern(c, "copy_literal_words")
private func copyLiteralWords(_ destination: UnsafeMutablePointer<Int>, _ source: UnsafePointer<Int>, _ count: Int)

private var scan = InlineArray<510, Int>(repeating: 0)
private var packed = InlineArray<1024, Int>(repeating: 0)



private func run_at(_ start: Int) -> Int {
    var length = 1
    while length < 128 && start + length < 510 && scan[start] == scan[start + length] {
        length += 1
    }
    return length
}

@_cdecl("benchmark")
public func benchmark() -> Int {
    var digest = 17
    for row in (0)..<(131) {
        for pixel in (0)..<(510) {
            let band = (pixel / 37 + row * 3) % 7
            scan[pixel] = if band < 4 {
                (band * 39 + row / 9) % 256
            } else {
                (pixel * 13 + row * 29 + pixel / 3) % 256
            }
        }
        var source = 0
        var encoded = 0
        while source < 510 {
            let repeated = run_at(source)
            if repeated >= 3 {
                packed[encoded] = 257 - repeated
                packed[encoded + 1] = scan[source]
                encoded += 2
                source += repeated
            } else {
                var literals = 0
                while literals < 128 && source + literals < 510 && run_at(source + literals) < 3 {
                    literals += 1
                }
                packed[encoded] = literals - 1
                encoded += 1
                // PackBits literal sequences are copied as contiguous spans.
                withUnsafeMutablePointer(to: &packed) { destination in
                    withUnsafePointer(to: &scan) { input in
                        destination.withMemoryRebound(to: Int.self, capacity: 1024) { dst in
                            input.withMemoryRebound(to: Int.self, capacity: 510) { src in
                                copyLiteralWords(dst.advanced(by: encoded), src.advanced(by: source), literals)
                            }
                        }
                    }
                }
                encoded += literals
                source += literals
            }
        }

        var consumed = 0
        var decoded = 0
        while consumed < encoded {
            let header = packed[consumed]
            consumed += 1
            if header >= 129 {
                for _ in (0)..<((257 - header)) {
                    let value = packed[consumed]
                    if scan[decoded] != value {
                        return -1
                    }
                    digest = (digest * 31 + value + decoded % 17) % 16777213
                    decoded += 1
                }
                consumed += 1
            } else {
                for _ in (0)..<((header + 1)) {
                    let value = packed[consumed]
                    if scan[decoded] != value {
                        return -1
                    }
                    digest = (digest * 31 + value + decoded % 17) % 16777213
                    consumed += 1
                    decoded += 1
                }
            }
        }
        digest = (digest * 31 + encoded * 7 + decoded) % 16777213
    }
    return digest
}
