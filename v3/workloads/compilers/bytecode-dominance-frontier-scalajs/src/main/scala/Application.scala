import scala.scalajs.wasm.annotation.WasmExport

object Application {
  private val v_head = new Array[Int](96)
  private val v_from = new Array[Int](192)
  private val v_tail = new Array[Int](192)
  private val v_to = new Array[Int](192)
  private val v_incoming = new Array[Int](96)
  private val v_incomingNext = new Array[Int](192)
  private val v_stack = new Array[Int](96)
  private val v_work = new Array[Int](96)
  private val v_seen = new Array[Int](96)
  private val v_order = new Array[Int](96)
  private val v_rank = new Array[Int](96)
  private val v_dominator = new Array[Int](96)
  private val v_frontier = new Array[Int](9216)

  private def p_link(v_index: Int, v_source: Int, v_target: Int): Unit = {
    v_from(v_index) = v_source
    v_to(v_index) = v_target
    v_tail(v_index) = v_head(v_source)
    v_head(v_source) = v_index
    v_incomingNext(v_index) = v_incoming(v_target)
    v_incoming(v_target) = v_index
    ()
  }

  private def p_intersect(startA: Int, startB: Int): Int = {
    var v_a = startA
    var v_b = startB
    locally {
      while ((v_a != v_b)) {
        locally {
          while ((v_rank(v_a) > v_rank(v_b))) {
            v_a = v_dominator(v_a)
          }
        }
        locally {
          while ((v_rank(v_b) > v_rank(v_a))) {
            v_b = v_dominator(v_b)
          }
        }
      }
    }
    return v_a
  }

  @WasmExport("benchmark")
  def benchmark(): Int = {
    var v_digest = 17
    locally {
      var v_code = 0
      while ((v_code < 36)) {
        locally {
          var v_block = 0
          while ((v_block < 96)) {
            v_head(v_block) = (-1)
            v_incoming(v_block) = (-1)
            v_seen(v_block) = 0
            v_dominator(v_block) = (-1)
            v_block += 1
          }
        }
        locally {
          var v_slot = 0
          while ((v_slot < 9216)) {
            v_frontier(v_slot) = 0
            v_slot += 1
          }
        }
        var v_edges = 0
        locally {
          var v_block = 0
          while ((v_block < 95)) {
            p_link(v_edges, v_block, (v_block + 1))
            v_edges += 1
            var v_jump = (1 + ((((37 * v_block) + (19 * v_code)) + (11 * (v_block / 7))) % 95))
            if ((((v_jump != v_block) && (v_jump != (v_block + 1))) && (((v_block + v_code) % 5) != 0))) {
              p_link(v_edges, v_block, v_jump)
              v_edges += 1
            }
            v_block += 1
          }
        }
        var v_depth = 0
        var v_finished = 0
        v_stack(0) = 0
        v_work(0) = v_head(0)
        v_seen(0) = 1
        locally {
          while ((v_depth >= 0)) {
            var v_edge = v_work(v_depth)
            if ((v_edge < 0)) {
              var v_block = v_stack(v_depth)
              v_order(v_finished) = v_block
              v_rank(v_block) = (95 - v_finished)
              v_finished += 1
              v_depth -= 1
            } else {
              v_work(v_depth) = v_tail(v_edge)
              var v_target = v_to(v_edge)
              if ((v_seen(v_target) == 0)) {
                v_seen(v_target) = 1
                v_depth += 1
                v_stack(v_depth) = v_target
                v_work(v_depth) = v_head(v_target)
              }
            }
          }
        }
        v_dominator(0) = 0
        var v_changed = 1
        locally {
          while ((v_changed == 1)) {
            v_changed = 0
            locally {
              var v_index = 94
              while ((v_index >= 0)) {
                var v_block = v_order(v_index)
                var v_candidate = (-1)
                var v_edge = v_incoming(v_block)
                locally {
                  while ((v_edge >= 0)) {
                    var v_predecessor = v_from(v_edge)
                    if ((v_dominator(v_predecessor) >= 0)) {
                      v_candidate = (if ((v_candidate < 0)) v_predecessor else p_intersect(v_predecessor, v_candidate))
                    }
                    v_edge = v_incomingNext(v_edge)
                  }
                }
                if ((v_candidate != v_dominator(v_block))) {
                  v_dominator(v_block) = v_candidate
                  v_changed = 1
                }
                v_index -= 1
              }
            }
          }
        }
        locally {
          var v_block = 1
          while ((v_block < 96)) {
            var v_edge = v_incoming(v_block)
            if ((v_incomingNext(v_edge) >= 0)) {
              locally {
                while ((v_edge >= 0)) {
                  var v_runner = v_from(v_edge)
                  locally {
                    while ((v_runner != v_dominator(v_block))) {
                      v_frontier(((96 * v_runner) + v_block)) = 1
                      v_runner = v_dominator(v_runner)
                    }
                  }
                  v_edge = v_incomingNext(v_edge)
                }
              }
            }
            v_block += 1
          }
        }
        locally {
          var v_block = 0
          while ((v_block < 96)) {
            v_digest = ((((31 * v_digest) + v_dominator(v_block)) + v_block) % 16777213)
            locally {
              var v_join = 0
              while ((v_join < 96)) {
                if ((v_frontier(((96 * v_block) + v_join)) != 0)) {
                  v_digest = ((((31 * v_digest) + (v_join * 3)) + 7) % 16777213)
                }
                v_join += 1
              }
            }
            v_block += 1
          }
        }
        v_code += 1
      }
    }
    return v_digest
  }
}
