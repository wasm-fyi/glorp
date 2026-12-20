// Ported from glorp’s V implementation. The reference model is in reference.py.
private var snow = InlineArray<48, Int>(repeating: 0)
private var frozen = InlineArray<48, Int>(repeating: 0)



private func computeResult() -> Int {
    var digest = 17
    for year in (0)..<(33) {
        for basin in (0)..<(48) {
            snow[basin] = 410 + basin * 13
            frozen[basin] = 39
        }
        for day in (0)..<(180) {
            let loose_season = day / 6 - 15
            for basin in (0)..<(48) {
                let temp = loose_season + (day * 19 + basin * 13 + year * 17) % 17 - 8 - basin / 11
                let rain = (day * 13 + basin * 31 + year * 7 + day / 19 * 11) % 38
                var surface = 0
                if temp <= 0 {
                    snow[basin] += rain
                    let freeze = frozen[basin] - temp
                    frozen[basin] = if freeze > 90 { 90 } else { freeze }
                } else {
                    var potential = temp * (3 + basin % 4) + rain / 3
                    let thaw = if potential > frozen[basin] { frozen[basin] } else { potential }
                    frozen[basin] -= thaw
                    potential -= thaw
                    let water = if potential > snow[basin] { snow[basin] } else { potential }
                    snow[basin] -= water
                    surface = water + rain
                }
                if day % 3 == 0 {
                    digest = (digest * 31 + surface * 17 + snow[basin] + frozen[basin] * 3) % 16777213
                }
            }
        }
    }
    return digest
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    Int32(truncatingIfNeeded: computeResult())
}
