import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_lockedBy = new Array[Int](576)
  private val v_start = new Array[Int](2401)
  private val v_length = new Array[Int](2401)
  private val v_inactiveAt = new Array[Int](2401)
  private val v_timer = new Array[Int](2496)
  private val v_timerNext = new Array[Int](2401)
  private val v_timerLease = new Array[Int](2401)

  private def p_revoke(v_lease: Int): Unit = {
    locally {
      var v_i = 0
      while ((v_i < v_length(v_lease))) {
        v_lockedBy((v_start(v_lease) + v_i)) = 0
        v_i += 1
      }
    }
    v_inactiveAt(v_lease) = 0
    ()
  }

  private def p_schedule(v_event: Int, v_owner: Int, v_end: Int): Unit = {
    v_timerNext(v_event) = v_timer(v_end)
    v_timerLease(v_event) = v_owner
    v_timer(v_end) = v_event
    v_inactiveAt(v_owner) = v_end
    ()
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_trace = 0
      while ((v_trace < 31)) {
        locally {
          var v_position = 0
          while ((v_position < 576)) {
            v_lockedBy(v_position) = 0
            v_position += 1
          }
        }
        locally {
          var v_event = 0
          while ((v_event < 2496)) {
            v_timer(v_event) = 0
            v_event += 1
          }
        }
        locally {
          var v_request = 0
          while ((v_request < 2401)) {
            v_inactiveAt(v_request) = 0
            v_request += 1
          }
        }
        locally {
          var v_tick = 1
          while ((v_tick <= 2400)) {
            var v_event = v_timer(v_tick)
            locally {
              while ((v_event != 0)) {
                var v_token = v_timerLease(v_event)
                if ((v_inactiveAt(v_token) == v_tick)) {
                  p_revoke(v_token)
                  v_digest = ((((31 * v_digest) + (3 * v_token)) + 19) % 16777213)
                }
                v_event = v_timerNext(v_event)
              }
            }
            var v_action = ((((v_tick * 61) + (v_trace * 17)) + (v_tick / 19)) % 13)
            var v_previous = ((v_tick - 1) - (((v_tick * 13) + (v_trace * 59)) % 37))
            if ((v_action < 2)) {
              if (((v_previous > 0) && (v_inactiveAt(v_previous) > v_tick))) {
                p_revoke(v_previous)
                v_digest = ((((31 * v_digest) + (7 * v_previous)) + 37) % 16777213)
              } else {
                v_digest = (((31 * v_digest) + 17) % 16777213)
              }
            } else {
              if ((v_action < 4)) {
                if (((v_previous > 0) && (v_inactiveAt(v_previous) > v_tick))) {
                  var v_ttl = (3 + (((v_tick * 17) + (v_trace * 31)) % 49))
                  var v_expires = (v_inactiveAt(v_previous) + 1)
                  if (((v_tick + v_ttl) > v_expires)) {
                    v_expires = (v_tick + v_ttl)
                  }
                  p_schedule(v_tick, v_previous, v_expires)
                  v_digest = ((((31 * v_digest) + (5 * v_previous)) + v_expires) % 16777213)
                } else {
                  v_digest = (((31 * v_digest) + 23) % 16777213)
                }
              } else {
                var v_width = (1 + (((v_tick * 19) + (v_trace * 3)) % 23))
                var v_offset = ((((v_tick * 37) + (v_trace * 11)) + ((v_tick / 71) * 17)) % (576 - v_width))
                var v_conflict = 0
                locally {
                  var v_i = 0
                  while ((v_i < v_width)) {
                    if ((v_lockedBy((v_offset + v_i)) != 0)) {
                      v_conflict += 1
                    }
                    v_i += 1
                  }
                }
                if ((v_conflict == 0)) {
                  v_start(v_tick) = v_offset
                  v_length(v_tick) = v_width
                  var v_ttl = (5 + (((v_tick * 31) + (v_trace * 13)) % 41))
                  p_schedule(v_tick, v_tick, (v_tick + v_ttl))
                  locally {
                    var v_i = 0
                    while ((v_i < v_width)) {
                      v_lockedBy((v_offset + v_i)) = v_tick
                      v_i += 1
                    }
                  }
                  v_digest = (((((31 * v_digest) + (11 * v_width)) + v_offset) + v_ttl) % 16777213)
                } else {
                  v_digest = ((((31 * v_digest) + (13 * v_conflict)) + v_offset) % 16777213)
                }
              }
            }
            v_tick += 1
          }
        }
        locally {
          var v_pos = 0
          while ((v_pos < 576)) {
            v_digest = ((((31 * v_digest) + v_lockedBy(v_pos)) + v_pos) % 16777213)
            v_pos += 1
          }
        }
        v_trace += 1
      }
    }
    return v_digest
  }
}
