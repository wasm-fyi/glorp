// Ported from glorp’s V implementation. The reference model is in reference.py.
private var correction = InlineArray<88, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for calibration in (0)..<(28) {
        for temp in (0)..<(8) {
            for effort in (0)..<(11) {
                correction[temp * 11 + effort] =
                    (temp * 17 + effort * effort * 9 + calibration * 7) % 255 - 91
            }
        }
        for observation in (0)..<(3900) {
            let effort_coordinate = (observation * 137 + observation / 21 * 17) % 640
            let temp_coordinate = (observation * 23 + calibration * 17 + observation / 17 * 3) % 448
            let column = effort_coordinate / 64
            let row = temp_coordinate / 64
            let fx = effort_coordinate % 64
            let fy = temp_coordinate % 64
            let index = row * 11 + column
            let low = correction[index] * (64 - fx) + correction[index + 1] * fx
            let high = correction[index + 11] * (64 - fx) + correction[index + 12] * fx
            let adjustment = (low * (64 - fy) + high * fy) / 4096
            let nominal = effort_coordinate * 21 / 64 + 47
            digest = (digest * 31 + nominal + adjustment + 111) % 16777213
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
