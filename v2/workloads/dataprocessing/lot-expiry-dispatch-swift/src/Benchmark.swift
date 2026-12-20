// Ported from glorp’s V implementation. The reference model is in reference.py.
private var quantity = InlineArray<128, Int>(repeating: 0)
private var expiry = InlineArray<128, Int>(repeating: 0)
private var item = InlineArray<128, Int>(repeating: 0)



@_cdecl("benchmark")
public func benchmark() -> Int {
    var digest = 17
    for shipment in (0)..<(43) {
        var issued = 0
        var spoiled = 0
        for day in (0)..<(76) {
            if day < 65 && day % 4 != 3 {
                let loads = if (day + shipment) % 7 < 2 { 2 } else { 1 }
                for lane in (0)..<(loads) {
                    quantity[issued] = 5 + (day * 7 + lane * 13 + shipment * 3) % 29
                    expiry[issued] = day + 2 + (day * 11 + lane * 7 + shipment * 17) % 12
                    item[issued] = (day * 3 + lane * 7 + shipment) % 5
                    issued += 1
                }
            }
            let today = SIMD4(repeating: Int32(day))
            let vectorLimit = issued - issued % 4
            for base in stride(from: 0, to: vectorLimit, by: 4) {
                let bestBefore = SIMD4(Int32(expiry[base]), Int32(expiry[base+1]),
                                       Int32(expiry[base+2]), Int32(expiry[base+3]))
                let stock = SIMD4(Int32(quantity[base]), Int32(quantity[base+1]),
                                  Int32(quantity[base+2]), Int32(quantity[base+3]))
                let spoiledLanes = SIMD4<Int32>.zero.replacing(with: stock, where: bestBefore .< today)
                let remaining = stock &- spoiledLanes
                for lane in 0..<4 {
                    spoiled += Int(spoiledLanes[lane])
                    quantity[base + lane] = Int(remaining[lane])
                }
            }
            for lot in vectorLimit..<issued {
                if expiry[lot] < day && quantity[lot] > 0 {
                    spoiled += quantity[lot]
                    quantity[lot] = 0
                }
            }
            let product = (day * 3 + day / 9 + shipment * 7) % 5
            let asked = (day * 31 + shipment * 11) % 23
            var requested = asked
            while requested > 0 {
                var candidate = -1
                for lot in (0)..<(issued) {
                    if item[lot] == product && quantity[lot] > 0 {
                        if candidate < 0 || expiry[lot] < expiry[candidate] {
                            candidate = lot
                        }
                    }
                }
                if candidate < 0 {
                    break
                }
                let used = if quantity[candidate] > requested { requested } else { quantity[candidate] }
                quantity[candidate] -= used
                requested -= used
                digest = (digest * 31 + 7 * candidate + used * 3 + 11 * product) % 16777213
            }
            digest = (digest * 31 + requested * 27 + spoiled + day) % 16777213
        }
    }
    return digest
}
