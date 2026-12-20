// Ported from glorp’s V implementation. The reference model is in reference.py.
private var position = InlineArray<102, Int>(repeating: 0)
private var tangent = InlineArray<102, Int>(repeating: 0)



private func channels(_ a: Int, _ b: Int, _ c: Int, _ d: Int) -> SIMD4<Int32> {
    SIMD4(Int32(a), Int32(b), Int32(c), Int32(d))
}

@_cdecl("benchmark")
public func benchmark() -> Int {
    var digest = 17
    for clip in (0)..<(43) {
        for track in (0)..<(6) {
            for key in (0)..<(17) {
                let i = track * 17 + key
                position[i] = (key * 43 + clip * 17 + track * 51 + key / 3 * 29) % 271 - 130
                tangent[i] = (key * 11 + track * 13 + clip * 17) % 57 - 28
            }
        }
        for frame in (0)..<(704) {
            let elapsed = frame * 11 % 704
            let key = elapsed / 44
            let t = elapsed % 44
            let a = t * t * (2 * t - 3 * 44) + 44 * 44 * 44
            let b = t * (t - 44) * (t - 44)
            let c = t * t * (3 * 44 - 2 * t)
            let d = t * t * (t - 44)
            // Interpolate the first four animation channels in parallel.
            let origins = channels(position[key], position[key + 17], position[key + 34], position[key + 51])
            let originTangents = channels(tangent[key], tangent[key + 17], tangent[key + 34], tangent[key + 51])
            let endKey = key + 1
            let ends = channels(position[endKey], position[endKey + 17], position[endKey + 34], position[endKey + 51])
            let endTangents = channels(tangent[endKey], tangent[endKey + 17], tangent[endKey + 34], tangent[endKey + 51])
            let values = SIMD4(repeating: Int32(a)) &* origins &+ SIMD4(repeating: Int32(b)) &* originTangents
                &+ SIMD4(repeating: Int32(c)) &* ends &+ SIMD4(repeating: Int32(d)) &* endTangents
            for track in 0..<4 {
                let value = Int(values[track]) / (44 * 44 * 44)
                digest = (digest * 31 + value + 184 + 11 * track) % 16777213
            }
            for track in 4..<6 {
                let index = track * 17 + key
                let value = (a * position[index] + b * tangent[index] +
                    c * position[index + 1] + d * tangent[index + 1]) / (44 * 44 * 44)
                digest = (digest * 31 + value + 184 + 11 * track) % 16777213
            }
        }
    }
    return digest
}
