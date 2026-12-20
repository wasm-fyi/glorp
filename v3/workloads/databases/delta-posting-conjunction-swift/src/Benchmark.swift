private struct Postings {
    var bytes = InlineArray<4608, UInt8>(repeating: 0)
    var count = 0
    var previous = 0

    mutating func append(_ id: Int) {
        var delta = id - previous
        previous = id
        while delta >= 128 {
            bytes[count] = UInt8(128 + delta % 128)
            count += 1
            delta /= 128
        }
        bytes[count] = UInt8(delta)
        count += 1
    }

    mutating func reset() {
        count = 0
        previous = 0
    }
}

private struct Cursor {
    var position = 0
    var document = 0

    mutating func advance(in stream: borrowing Postings) -> Bool {
        if position == stream.count { return false }
        var magnitude = 1
        while stream.bytes[position] >= 128 {
            document += Int(stream.bytes[position] - 128) * magnitude
            position += 1
            magnitude *= 128
        }
        document += Int(stream.bytes[position]) * magnitude
        position += 1
        return true
    }
}

private var left = Postings()
private var right = Postings()
private var intersection = Postings()

@_cdecl("benchmark")
public func benchmark() -> Int32 {
    var digest = 17
    for corpus in 0..<41 {
        left.reset()
        right.reset()
        intersection.reset()
        for slot in 0..<2304 {
            let id = 1 + slot * 5 + slot / 19 * (13 + corpus % 89)
            if (7 * slot + 11 * corpus + slot / 31) % 173 < 37 {
                left.append(id)
            }
            if (13 * slot + 31 * corpus + slot / 43) % 191 < 41 {
                right.append(id)
            }
        }
        var leftCursor = Cursor()
        var rightCursor = Cursor()
        var hasLeft = leftCursor.advance(in: left)
        var hasRight = rightCursor.advance(in: right)
        var hits = 0
        while hasLeft && hasRight {
            if leftCursor.document == rightCursor.document {
                intersection.append(leftCursor.document)
                hits += 1
                hasLeft = leftCursor.advance(in: left)
                hasRight = rightCursor.advance(in: right)
            } else if leftCursor.document < rightCursor.document {
                hasLeft = leftCursor.advance(in: left)
            } else {
                hasRight = rightCursor.advance(in: right)
            }
        }
        for index in 0..<intersection.count {
            digest = (31 * digest + Int(intersection.bytes[index]) + 7 * index) % 16777213
        }
        digest = (31 * digest + hits + 3 * intersection.count) % 16777213
    }
    return Int32(truncatingIfNeeded: digest)
}
