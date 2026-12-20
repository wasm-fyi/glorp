@_extern(c, "parse_ingress")
private func parseIngress(_ bytes: UnsafeRawPointer, _ count: Int, _ previous: Int, _ fields: UnsafeMutableRawPointer) -> Int32

@_extern(c, "ingress_copy")
private func copyIngress(_ out: UnsafeMutableRawPointer, _ source: UnsafeRawPointer, _ count: Int)

@_extern(c, "ingress_discard")
private func discardIngress(_ bytes: UnsafeMutableRawPointer, _ consumed: Int, _ remaining: Int)

@_extern(c, "clear_rollup")
private func clearRollup(_ bytes: UnsafeMutableRawPointer, _ count: Int)

private var transcript = InlineArray<1048576, UInt8>(repeating: 0)
private var ingress = InlineArray<447, UInt8>(repeating: 0)
private var fields = InlineArray<4, Int32>(repeating: 0)
private var keys = InlineArray<2048, Int>(repeating: 0)
private var times = InlineArray<2048, Int>(repeating: 0)
private var hits = InlineArray<32, Int>(repeating: 0)
private var origins = InlineArray<32, Int>(repeating: 0)
private var payload = InlineArray<32, Int>(repeating: 0)

private func clear<Buffer>(_ buffer: inout Buffer) {
    withUnsafeMutablePointer(to: &buffer) { pointer in
        clearRollup(UnsafeMutableRawPointer(pointer), MemoryLayout<Buffer>.size)
    }
}

private func append(_ literal: StaticString, _ start: inout Int) {
    for i in 0..<literal.utf8CodeUnitCount {
        transcript[start] = literal.utf8Start[i]
        start += 1
    }
}

private func appendNumber(_ value: Int, _ start: inout Int) {
    if value >= 100 {
        transcript[start] = 48 + UInt8(value / 100)
        start += 1
    }
    if value >= 10 {
        transcript[start] = 48 + UInt8(value / 10 % 10)
        start += 1
    }
    transcript[start] = 48 + UInt8(value % 10)
    start += 1
}

private func makeTrace(_ trace: Int) -> Int {
    var end = 0
    for sequence in 0..<8192 {
        let depot = (sequence / 73 + 13 * trace + 19 * sequence) % 32
        let item = sequence % 9 < 4
            ? (sequence / 9 + 17 * depot) % 43
            : (37 * sequence + 101 * (sequence / 11) + 23 * trace) % 457
        append(sequence % 11 == 0 ? "HEAD /catalog/" : "GET /catalog/", &end)
        appendNumber(depot, &end)
        append("/", &end)
        appendNumber(item, &end)
        append(" HTTP/1.1\r\nHost: catalog.local\r\nAccept-Encoding: ", &end)
        append((13 * sequence + 17 * trace) % 5 < 3 ? "br" : "identity", &end)
        append("\r\nContent-Length: 0\r\n\r\n", &end)
    }
    return end
}

private func decimal(_ cursor: inout Int, _ limit: Int) -> Int {
    var value = 0
    let first = cursor
    while cursor < limit && ingress[cursor] >= 48 && ingress[cursor] <= 57 {
        value = 10 * value + Int(ingress[cursor] - 48)
        cursor += 1
    }
    return cursor == first ? -1 : value
}

private func recordRoute(_ sequence: Int) -> Bool {
    let prefix: StaticString = "/catalog/"
    let start = Int(fields[0])
    let end = start + Int(fields[1])
    guard end > start + prefix.utf8CodeUnitCount else { return false }
    for offset in 0..<prefix.utf8CodeUnitCount {
        if ingress[start+offset] != prefix.utf8Start[offset] { return false }
    }
    var cursor = start + prefix.utf8CodeUnitCount
    let depot = decimal(&cursor, end)
    guard depot >= 0 && depot < 32 && cursor < end && ingress[cursor] == 47 else { return false }
    cursor += 1
    let item = decimal(&cursor, end)
    guard item >= 0 && item < 457 && cursor == end else { return false }
    let head = Int(fields[2])
    let compressed = Int(fields[3])
    let key = 1 + 4 * (457 * depot + item) + 2 * head + compressed
    let slot = (131 * key + key / 7) % 2048
    if keys[slot] == key && sequence - times[slot] <= 191 {
        hits[depot] += 1
    } else {
        origins[depot] += 1
        let bytes = 831 + (item * 163 + depot * 293) % 44201
        if head == 0 {
            payload[depot] += compressed == 1 ? bytes * 3 / 5 : bytes
        }
        keys[slot] = key
    }
    times[slot] = sequence
    return true
}

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    var digest = 17
    for trace in 0..<16 {
        clear(&keys)
        clear(&times)
        clear(&hits)
        clear(&origins)
        clear(&payload)
        let end = makeTrace(trace)
        var next = 0
        var buffered = 0
        var previous = 0
        var sequence = 0
        while next < end {
            let chunk = min(end - next, 23 + (next / 7 + trace * 11) % 127)
            guard buffered + chunk <= 447 else { return -1 }
            withUnsafeMutablePointer(to: &ingress) { output in
                withUnsafePointer(to: &transcript) { input in
                    copyIngress(UnsafeMutableRawPointer(output).advanced(by: buffered),
                        UnsafeRawPointer(input).advanced(by: next), chunk)
                }
            }
            buffered += chunk
            next += chunk
            while buffered > 0 {
                let parsed = withUnsafePointer(to: &ingress) { input in
                    withUnsafeMutablePointer(to: &fields) { output in
                        parseIngress(UnsafeRawPointer(input), buffered, previous, UnsafeMutableRawPointer(output))
                    }
                }
                if parsed == -2 {
                    previous = buffered
                    break
                }
                guard parsed > 0 && recordRoute(sequence) else { return -1 }
                sequence += 1
                buffered -= Int(parsed)
                withUnsafeMutablePointer(to: &ingress) { input in
                    discardIngress(UnsafeMutableRawPointer(input), Int(parsed), buffered)
                }
                previous = 0
            }
        }
        guard buffered == 0 && sequence == 8192 else { return -1 }
        for depot in 0..<32 {
            digest = (31 * digest + hits[depot]) % 16777213
            digest = (31 * digest + origins[depot]) % 16777213
            digest = (31 * digest + payload[depot]) % 16777213
        }
    }
    return Int32(digest)
}
