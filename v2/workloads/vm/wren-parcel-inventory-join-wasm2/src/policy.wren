class Audit {
  static coldPallets(lane) {
    return Fiber.new {
      for (manifest in 0...203) {
        var kind = ((manifest * 29) ^ (lane * 37 + (manifest >> 2))) % 73
        if (kind % 4 != 0) Fiber.yield([kind, 1 + ((manifest + lane * 11) % 37)])
      }
      return null
    }
  }

  static claims(lane) {
    return Fiber.new {
      for (claim in 0...157) {
        var kind = ((claim * 11) ^ (lane * 13 + (claim >> 1))) % 73
        if (kind % 5 != 0) Fiber.yield([kind, 1 + ((claim + lane * 17) % 31)])
      }
      return null
    }
  }

  static run() {
    var result = 0
    for (lane in 0...17) {
      var left = coldPallets(lane)
      var right = claims(lane)
      var byKind = List.filled(73, 0)
      while (!left.isDone || !right.isDone) {
        if (!left.isDone) {
          var pallet = left.call()
          if (pallet != null) byKind[pallet[0]] = byKind[pallet[0]] + pallet[1]
        }
        if (!right.isDone) {
          var claim = right.call()
          if (claim != null) {
            var available = byKind[claim[0]].min(claim[1])
            byKind[claim[0]] = byKind[claim[0]] - available
            result = result + (claim[1] - available) * (claim[0] + 1)
          }
        }
      }
      for (kind in 0...73) result = result + byKind[kind] * (lane + 1)
    }
    return result
  }
}
