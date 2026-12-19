fn make_node(
  id : Int,
  kind : NodeKind,
  inputs : Array[Int],
  params : Array[Double],
  delay_len : Int,
  kernel : (DspNode, Array[Array[Double]], Int, Int) -> Unit
) -> DspNode {
  {
    id,
    kind,
    inputs,
    input_bufs: [],
    params,
    state: DspState::new(delay_len),
    buf_id: 0,
    kernel,
  }
}

fn build_poly_synth_dag() -> Array[DspNode] {
  // Deliberately non-topological node insertion order to exercise Kahn's sort
  // & liveness-colored buffer reuse:
  // 0: OutputSink <- 9
  // 1: OscSaw(110 Hz)
  // 2: OscSaw(110.7 Hz detuned)
  // 3: OscSine(220 Hz sub/octave)
  // 4: Mixer(1, 2, 3)
  // 5: WaveShaper(drive=1.8) <- 4
  // 6: BiquadLowpass(1450 Hz, Q=1.4) <- 5
  // 7: GainEnv(0.85, lfo=4.5 Hz) <- 6
  // 8: CombDelay(fb=0.48, wet=0.35, len=257) <- 7
  // 9: BiquadLowpass(3200 Hz, Q=0.8) <- 8
  [
    make_node(0, OutputSink, [9], [], 1, kernel_sink),
    make_node(1, OscSaw, [], [110.0, 0.38], 1, kernel_osc_saw),
    make_node(2, OscSaw, [], [110.7, 0.35], 1, kernel_osc_saw),
    make_node(3, OscSine, [], [220.0, 0.25], 1, kernel_osc_sine),
    make_node(4, Mixer, [1, 2, 3], [0.45, 0.45, 0.35], 1, kernel_mixer),
    make_node(5, WaveShaper, [4], [1.85], 1, kernel_waveshaper),
    make_node(6, BiquadLowpass, [5], [1450.0, 1.4], 1, kernel_biquad_lp),
    make_node(7, GainEnv, [6], [0.85, 4.5], 1, kernel_gain_env),
    make_node(8, CombDelay, [7], [0.48, 0.35], 257, kernel_comb_delay),
    make_node(9, BiquadLowpass, [8], [3200.0, 0.8], 1, kernel_biquad_lp),
  ]
}

fn build_formant_fx_dag() -> Array[DspNode] {
  // Parallel 3-band formant filter bank fed by dual oscillators -> mixer -> comb
  // 0: OscSaw(146.83 Hz)
  // 1: OscSine(293.66 Hz)
  // 2: Mixer(0, 1)
  // 3: BiquadBandpass(730 Hz, Q=4.2) <- 2
  // 4: BiquadBandpass(1090 Hz, Q=5.0) <- 2
  // 5: BiquadBandpass(2440 Hz, Q=6.2) <- 2
  // 6: Mixer(3, 4, 5)
  // 7: WaveShaper(drive=1.4) <- 6
  // 8: CombDelay(fb=0.38, wet=0.28, len=193) <- 7
  // 9: OutputSink <- 8
  [
    make_node(0, OscSaw, [], [146.83, 0.55], 1, kernel_osc_saw),
    make_node(1, OscSine, [], [293.66, 0.25], 1, kernel_osc_sine),
    make_node(2, Mixer, [0, 1], [0.7, 0.4], 1, kernel_mixer),
    make_node(3, BiquadBandpass, [2], [730.0, 4.2], 1, kernel_biquad_bp),
    make_node(4, BiquadBandpass, [2], [1090.0, 5.0], 1, kernel_biquad_bp),
    make_node(5, BiquadBandpass, [2], [2440.0, 6.2], 1, kernel_biquad_bp),
    make_node(6, Mixer, [3, 4, 5], [1.0, 0.65, 0.35], 1, kernel_mixer),
    make_node(7, WaveShaper, [6], [1.4], 1, kernel_waveshaper),
    make_node(8, CombDelay, [7], [0.38, 0.28], 193, kernel_comb_delay),
    make_node(9, OutputSink, [8], [], 1, kernel_sink),
  ]
}

fn build_cyclic_bad_dag() -> Array[DspNode] {
  [
    make_node(0, OscSine, [], [440.0, 0.5], 1, kernel_osc_sine),
    make_node(1, Mixer, [0, 2], [0.5, 0.5], 1, kernel_mixer),
    make_node(2, BiquadLowpass, [1], [1200.0, 1.0], 1, kernel_biquad_lp),
    make_node(3, OutputSink, [2], [], 1, kernel_sink),
  ]
}

fn build_invalid_param_dag() -> Array[DspNode] {
  [
    make_node(0, OscSine, [], [-50.0, 0.5], 1, kernel_osc_sine),
    make_node(1, OutputSink, [0], [], 1, kernel_sink),
  ]
}

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let mut z = h ^ v
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn run_dag_checksum(nodes : Array[DspNode], blocks : Int, h0 : UInt64) -> UInt64 {
  let mut h = h0
  try {
    let plan = compile_dsp_graph(nodes)
    h = fnv_mix(h, plan.order.length().to_uint64())
    h = fnv_mix(h, plan.num_scratch_bufs.to_uint64())
    for i = 0; i < plan.order.length(); i = i + 1 {
      h = fnv_mix(h, plan.order[i].to_uint64())
    }
    for b = 0; b < blocks; b = b + 1 {
      run_dsp_block(nodes, plan, b)
      let sink = plan.scratch_arena[plan.sink_buf_id]
      for s = 0; s < BLOCK_SIZE; s = s + 4 {
        let q = (sink[s] * 8192.0).to_int64()
        h = (h ^ q.reinterpret_as_uint64()) * 1099511628211UL
      }
    }
  } catch {
    CycleDetected(cnt) => h = fnv_mix(h, (0xC1C10000 + cnt).to_uint64())
    DisconnectedInput(n, src) => h = fnv_mix(h, (0xD15C0000 + n * 31 + src).to_uint64())
    InvalidParam(n) => h = fnv_mix(h, (0xBAD00000 + n).to_uint64())
  }
  h
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  // Run two valid modular audio DAGs for 64 blocks (8,192 samples) each
  h = run_dag_checksum(build_poly_synth_dag(), 64, h)
  h = run_dag_checksum(build_formant_fx_dag(), 64, h)

  // Verify exception-safe rejection of cyclic & malformed DSP graphs
  h = run_dag_checksum(build_cyclic_bad_dag(), 1, h)
  h = run_dag_checksum(build_invalid_param_dag(), 1, h)

  h
}
