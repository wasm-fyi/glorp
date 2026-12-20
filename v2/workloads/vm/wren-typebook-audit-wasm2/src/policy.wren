class Permit {
  construct new(format, end, clients) {
    _format = format
    _end = end
    _clients = clients
  }
  usable(date, client) {
    return date <= _end && (_clients & (1 << client)) != 0
  }
  format { _format }
}

class Audit {
  static run() {
    var permits = {}
    for (t in 0...243) {
      var face = t % 61
      if (!permits.containsKey(face)) permits[face] = []
      permits[face].add(Permit.new(t % 7, 179 + (t * 31 % 290), ((t * 197) ^ 1083) & 2047))
    }
    var total = 0
    for (date in 79...441) {
      for (client in 0...11) {
        var face = (date * 37 + client * 11) % 65
        var profile = permits[face]
        var bits = 0
        if (profile != null) {
          for (p in profile) {
            if (p.usable(date, client)) bits = bits | (1 << p.format)
          }
        }
        total = total + (date - 12) * (bits + 1) * (client + 1)
      }
    }
    return total
  }
}
