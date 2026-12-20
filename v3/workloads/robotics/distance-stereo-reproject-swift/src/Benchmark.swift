// Ported from glorp’s V implementation. The reference model is in reference.py.
private var disparity = InlineArray<1536, Int>(repeating: 0)
private var depth = InlineArray<1536, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for capture in (0)..<(49) {
        for i in (0)..<(1536) {
            let x = i % 64
            let y = i / 64
            let missing = (x * 13 + y * 17 + capture * 5) % 19 < 2
            disparity[i] = if missing { 0 } else { 16 + (x * 9 + y * 29 + capture * 31) % 71 }
        }
        for y in (0)..<(24) {
            for x in (0)..<(64) {
                let i = y * 64 + x
                var distance = disparity[i]
                if distance == 0 && x > 0 && x < 63 {
                    let left = disparity[i - 1]
                    let right = disparity[i + 1]
                    if left > 0 && right > 0 && left - right < 24 && right - left < 24 {
                        distance = (left + right + 1) / 2
                    }
                }
                if distance == 0 {
                    depth[i] = 0
                } else {
                    depth[i] = (92160 + distance / 2) / distance
                }
            }
        }
        for i in (0)..<(1536) {
            if depth[i] != 0 {
                let lateral = (i % 64 - 32) * depth[i] / 384
                let dig = depth[i] + lateral + 1
                digest = (digest * 31 + dig) % 16777213
            }
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
