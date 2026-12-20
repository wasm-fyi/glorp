import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_TICKS_PER_QUARTER = 480
  private val v_MODULUS = 16777213
  private val v_tempoTicks = new Array[Int](73)
  private val v_tempoValues = new Array[Int](73)
  private val v_eventTicks = new Array[Int](369)
  private val v_eventVoices = new Array[Int](369)

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_sequence = 0
      while ((v_sequence < 29)) {
        v_tempoTicks(0) = 0
        locally {
          var v_ratio = 0
          while ((v_ratio < 73)) {
            if ((v_ratio > 0)) {
              v_tempoTicks(v_ratio) = ((v_tempoTicks((v_ratio - 1)) + 41) + (((v_ratio * 151) + (v_sequence * 37)) % 487))
            }
            v_tempoValues(v_ratio) = (240000 + (((v_ratio * 6713) + (v_sequence * 11807)) % 700000))
            v_ratio += 1
          }
        }
        var v_tick = 0
        locally {
          var v_event = 0
          while ((v_event < 369)) {
            v_tick += (3 + ((((v_event * 17) + (v_sequence * 13)) + ((v_event / 21) * 31)) % 71))
            v_eventTicks(v_event) = v_tick
            v_eventVoices(v_event) = (((v_event * 31) + (v_sequence * 17)) % 163)
            v_event += 1
          }
        }
        var v_tempo = 0
        var v_clockTick = 0
        var v_micros = 0
        var v_fraction = 0
        locally {
          var v_event = 0
          while ((v_event < 369)) {
            var v_target = v_eventTicks(v_event)
            locally {
              while ((((v_tempo + 1) < 73) && (v_tempoTicks((v_tempo + 1)) <= v_target))) {
                var v_boundary = v_tempoTicks((v_tempo + 1))
                var v_scaled = (((v_boundary - v_clockTick) * v_tempoValues(v_tempo)) + v_fraction)
                v_micros += (v_scaled / v_TICKS_PER_QUARTER)
                v_fraction = (v_scaled % v_TICKS_PER_QUARTER)
                v_clockTick = v_boundary
                v_tempo += 1
              }
            }
            var v_scaled = (((v_target - v_clockTick) * v_tempoValues(v_tempo)) + v_fraction)
            v_micros += (v_scaled / v_TICKS_PER_QUARTER)
            v_fraction = (v_scaled % v_TICKS_PER_QUARTER)
            v_clockTick = v_target
            v_digest = ((((((v_digest * 31) + (v_micros % 100003)) + (7 * v_eventVoices(v_event))) + (13 * v_tempo)) + v_fraction) % v_MODULUS)
            v_event += 1
          }
        }
        v_sequence += 1
      }
    }
    return v_digest
  }
}
