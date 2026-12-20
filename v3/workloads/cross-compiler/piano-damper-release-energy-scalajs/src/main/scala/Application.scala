import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private def mix(digest: Int, value: Int): Int = (digest * 31 + value) % 16777213

  // Tracks string envelope decay and sympathetically coupled dampers through repeated pedal changes.
  private val amplitude = new Array[Int](88)
  private val target_amp = new Array[Int](88)
  private val release_tick = new Array[Int](88)
  @WasmExport("benchmark")
  def benchmark(): Int = {
    var digest = 17
    var performance = 0
    while (performance < 45) {
      var note = 0
      while (note < 88) {
        amplitude(note) = 0
        release_tick(note) = 0
        note = note + 1
      }
      var tick = 0
      while (tick < 240) {
        var attack = (17 * tick + 11 * performance) % 88
        amplitude(attack) = 370 + (19 * tick + 17 * performance) % 600
        release_tick(attack) = tick + 3 + tick % 17
        var pedal = (tick / 7 + performance) % 5
        note = 0
        while (note < 88) {
          var level = amplitude(note)
          if (tick >= release_tick(note)) {
            level = level * (7 + pedal) / 13
          } else {
            level = level * 17 / 19
          }
          if (note >= 12 && pedal >= 3) {
            level = level + amplitude(note - 12) / 19
          }
          target_amp(note) = level
          note = note + 1
        }
        note = 0
        var envelope = 0
        while (note < 88) {
          amplitude(note) = target_amp(note)
          envelope = envelope + amplitude(note) * (1 + note % 7)
          note = note + 1
        }
        if (tick % 6 == 5) {
          digest = mix(digest, envelope)
        }
        tick = tick + 1
      }
      performance = performance + 1
    }
    return digest
  }
}
