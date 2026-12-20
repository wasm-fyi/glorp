// Ported from glorp’s V implementation. The reference model is in reference.py.
private var current = InlineArray<1280, Int>(repeating: 0)
private var source = InlineArray<1280, Int>(repeating: 0)
private var missing = InlineArray<1280, Int>(repeating: 0)



private func neighbors(_ first: Int) -> SIMD4<Int32> {
    SIMD4(Int32(source[first]), Int32(source[first + 1]),
        Int32(source[first + 2]), Int32(source[first + 3]))
}

@_cdecl("benchmark")
public func benchmark() -> Int {
    var digest = 17
    for plate in (0)..<(27) {
        for index in (0)..<(1280) {
            let x = index % 40
            let y = index / 40
            let intensity = (x * 7 + y * 13 + x * y + plate * 11) % 256
            let center_x = 10 + plate * 3 % 22
            let center_y = 6 + plate * 5 % 20
            let dx = x - center_x
            let dy = y - center_y
            let damaged = x > 0 && x < 39 && y > 0 && y < 31 && dx * dx * 2 + dy * dy < 40
            missing[index] = if damaged { 1 } else { 0 }
            source[index] = if damaged { 128 } else { intensity }
            current[index] = source[index]
        }
        for _ in (0)..<(28) {
            // Compute four Jacobi updates from the previous image before writeback.
            var first = 41
            while first + 4 <= 1239 {
                let mask = missing[first] | missing[first + 1] | missing[first + 2] | missing[first + 3]
                if mask != 0 {
                    let horizontal = neighbors(first - 1) &+ neighbors(first + 1)
                    let vertical = neighbors(first - 40) &+ neighbors(first + 40)
                    let average = (horizontal &+ vertical &+ SIMD4(repeating: 2)) &>> 2
                    for lane in 0..<4 where missing[first + lane] == 1 {
                        current[first + lane] = Int(average[lane])
                    }
                }
                first += 4
            }
            for index in first..<1239 where missing[index] == 1 {
                current[index] = (source[index - 1] + source[index + 1] +
                    source[index - 40] + source[index + 40] + 2) / 4
            }
            for index in (41)..<(1239) {
                if missing[index] == 1 {
                    source[index] = current[index]
                }
            }
        }
        for index in (0)..<(1280) {
            if missing[index] == 1 {
                digest = (digest * 31 + index * 3 + current[index]) % 16777213
            }
        }
    }
    return digest
}
