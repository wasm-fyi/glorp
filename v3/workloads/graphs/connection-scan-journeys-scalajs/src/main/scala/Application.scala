import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_destination = new Array[Int](768)
  private val v_origin = new Array[Int](768)
  private val v_departure = new Array[Int](768)
  private val v_arrival = new Array[Int](768)
  private val v_labels = new Array[Int](48)
  private val v_boardings = new Array[Int](48)

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_checksum = 17
    locally {
      var v_timetable = 0
      while ((v_timetable < 23)) {
        locally {
          var v_leg = 0
          while ((v_leg < 768)) {
            var v_from = ((((v_leg * 13) + (v_timetable * 29)) + ((v_leg / 17) * 7)) % 48)
            var v_distance = (1 + (((v_leg * 11) + (v_timetable * 5)) % 15))
            v_origin(v_leg) = v_from
            v_destination(v_leg) = ((v_from + v_distance) % 48)
            v_departure(v_leg) = ((v_leg * 3) + ((v_leg + v_timetable) % 3))
            v_arrival(v_leg) = (((v_departure(v_leg) + 9) + (2 * v_distance)) + (((v_leg * 7) + v_timetable) % 37))
            v_leg += 1
          }
        }
        locally {
          var v_query = 0
          while ((v_query < 81)) {
            locally {
              var v_stop = 0
              while ((v_stop < 48)) {
                v_labels(v_stop) = 8192
                v_boardings(v_stop) = 1024
                v_stop += 1
              }
            }
            var v_source = (((v_query * 13) + (v_timetable * 11)) % 48)
            var v_start = (((v_query * 29) + (v_timetable * 73)) % 1320)
            v_labels(v_source) = v_start
            v_boardings(v_source) = 0
            locally {
              var v_edge = 0
              while ((v_edge < 768)) {
                var v_from = v_origin(v_edge)
                var v_to = v_destination(v_edge)
                var v_walks = (if ((v_boardings(v_from) > 0)) (4 + (v_from % 7)) else 0)
                if (((v_labels(v_from) + v_walks) <= v_departure(v_edge))) {
                  var v_incomingHops = (v_boardings(v_from) + 1)
                  if (((v_arrival(v_edge) < v_labels(v_to)) || ((v_arrival(v_edge) == v_labels(v_to)) && (v_incomingHops < v_boardings(v_to))))) {
                    v_labels(v_to) = v_arrival(v_edge)
                    v_boardings(v_to) = v_incomingHops
                  }
                }
                v_edge += 1
              }
            }
            locally {
              var v_stop = 0
              while ((v_stop < 48)) {
                var v_result = (if ((v_labels(v_stop) == 8192)) (41 + v_stop) else ((v_labels(v_stop) - v_start) + (101 * v_boardings(v_stop))))
                v_checksum = (((31 * v_checksum) + v_result) % 16777213)
                v_stop += 1
              }
            }
            v_query += 1
          }
        }
        v_timetable += 1
      }
    }
    return v_checksum
  }
}
