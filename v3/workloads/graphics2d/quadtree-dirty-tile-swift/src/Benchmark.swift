// Ported from glorp’s V implementation. The reference model is in reference.py.
private var generation = InlineArray<4096, Int>(repeating: 0)
private var dirty = InlineArray<1365, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for scene in (0)..<(29) {
        for i in (0)..<(4096) {
            generation[i] = 0
        }
        for frame in (1)..<(87) {
            for change in (0)..<(42) {
                let x = (change * 71 + frame * 17 + scene * 31) % 64
                let y = (change * 11 + frame * 41 + scene * 23) % 64
                if generation[y * 64 + x] == frame {
                    continue
                }
                generation[y * 64 + x] = frame
                var side = 32
                var base = 0
                var row = y / 2
                var col = x / 2
                while side > 0 {
                    dirty[base + row * side + col] = frame + scene * 87
                    base += side * side
                    side /= 2
                    row /= 2
                    col /= 2
                }
            }
            var total = 0
            for i in (0)..<(1365) {
                if dirty[i] == frame + scene * 87 {
                    total += 1 + i % 31
                }
            }
            digest = (digest * 31 + 13 * total + frame) % 16777213
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
