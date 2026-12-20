pub const BLOCK_SIZE : Int = 128
pub const SAMPLE_RATE : Double = 48000.0

pub suberror GraphError {
  CycleDetected(Int)
  DisconnectedInput(Int, Int)
  InvalidParam(Int)
}

pub enum NodeKind {
  OscSine
  OscSaw
  BiquadLowpass
  BiquadBandpass
  WaveShaper
  CombDelay
  GainEnv
  Mixer
  OutputSink
}

pub struct DspState {
  mut phase : Double
  mut z1 : Double
  mut z2 : Double
  mut write_pos : Int
  delay_buf : Array[Double]
}

pub fn DspState::new(delay_len : Int) -> DspState {
  {
    phase: 0.0,
    z1: 0.0,
    z2: 0.0,
    write_pos: 0,
    delay_buf: Array::make(delay_len, 0.0),
  }
}

pub struct DspNode {
  id : Int
  kind : NodeKind
  inputs : Array[Int]
  input_bufs : Array[Int]
  params : Array[Double] // [freq/cutoff/gain/drive, q/feedback/amp, ...]
  state : DspState
  mut buf_id : Int
  kernel : (DspNode, Array[Array[Double]], Int, Int) -> Unit
}

pub struct CompiledPlan {
  order : Array[Int]
  num_scratch_bufs : Int
  scratch_arena : Array[Array[Double]]
  sink_buf_id : Int
}

pub fn compile_dsp_graph(nodes : Array[DspNode]) -> CompiledPlan raise GraphError {
  let n = nodes.length()
  if n == 0 {
    raise InvalidParam(0)
  }

  let indeg = Array::make(n, 0)
  let adj : Array[Array[Int]] = Array::makei(n, fn(_i) { [] })
  let mut sink_id = -1

  for i = 0; i < n; i = i + 1 {
    let node = nodes[i]
    match node.kind {
      OutputSink => sink_id = i
      OscSine | OscSaw => {
        if node.params.length() < 2 || node.params[0] <= 0.0 {
          raise InvalidParam(i)
        }
      }
      BiquadLowpass | BiquadBandpass => {
        if node.inputs.length() < 1 || node.params.length() < 2 || node.params[0] <= 10.0 {
          raise InvalidParam(i)
        }
      }
      _ => ()
    }

    for k = 0; k < node.inputs.length(); k = k + 1 {
      let src = node.inputs[k]
      if src < 0 || src >= n || src == i {
        raise DisconnectedInput(i, src)
      }
      adj[src].push(i)
      indeg[i] = indeg[i] + 1
    }
  }

  if sink_id < 0 {
    raise DisconnectedInput(-1, -1)
  }

  // Kahn's topological sort
  let q : @deque.Deque[Int] = @deque.new()
  for i = 0; i < n; i = i + 1 {
    if indeg[i] == 0 {
      q.push_back(i)
    }
  }

  let order : Array[Int] = []
  let topo_pos = Array::make(n, -1)
  while !q.is_empty() {
    match q.pop_front() {
      Some(u) => {
        topo_pos[u] = order.length()
        order.push(u)
        let children = adj[u]
        for j = 0; j < children.length(); j = j + 1 {
          let v = children[j]
          indeg[v] = indeg[v] - 1
          if indeg[v] == 0 {
            q.push_back(v)
          }
        }
      }
      None => break
    }
  }

  if order.length() != n {
    raise CycleDetected(n - order.length())
  }

  // Liveness analysis & greedy scratch buffer slot coloring
  let last_use = Array::make(n, 0)
  for t = 0; t < n; t = t + 1 {
    let u = order[t]
    last_use[u] = t
    let children = adj[u]
    for j = 0; j < children.length(); j = j + 1 {
      let v = children[j]
      if topo_pos[v] > last_use[u] {
        last_use[u] = topo_pos[v]
      }
    }
  }

  // Track when each scratch buffer slot becomes free (dead_after <= current topo_pos)
  let slot_dead_at : Array[Int] = []
  for t = 0; t < n; t = t + 1 {
    let u = order[t]
    // Find first buffer slot whose previous owner died strictly before t
    // (or died at <= t after inputs were read, so conservatively < t)
    let mut chosen = -1
    for s = 0; s < slot_dead_at.length(); s = s + 1 {
      if slot_dead_at[s] < t {
        chosen = s
        slot_dead_at[s] = last_use[u]
        break
      }
    }
    if chosen < 0 {
      chosen = slot_dead_at.length()
      slot_dead_at.push(last_use[u])
    }
    nodes[u].buf_id = chosen
  }

  for i = 0; i < n; i = i + 1 {
    nodes[i].input_bufs.clear()
    for k = 0; k < nodes[i].inputs.length(); k = k + 1 {
      let src_id = nodes[i].inputs[k]
      nodes[i].input_bufs.push(nodes[src_id].buf_id)
    }
  }

  let num_bufs = slot_dead_at.length()
  let arena = Array::makei(num_bufs, fn(_i) { Array::make(BLOCK_SIZE, 0.0) })
  {
    order,
    num_scratch_bufs: num_bufs,
    scratch_arena: arena,
    sink_buf_id: nodes[sink_id].buf_id,
  }
}

pub fn run_dsp_block(
  nodes : Array[DspNode],
  plan : CompiledPlan,
  block_idx : Int
) -> Unit {
  let len = plan.order.length()
  for t = 0; t < len; t = t + 1 {
    let nid = plan.order[t]
    let node = nodes[nid]
    (node.kernel)(node, plan.scratch_arena, block_idx, BLOCK_SIZE)
  }
}
