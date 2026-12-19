#include "graph_vm.h"
#include "glorp_shim.h"
#include "kiss_fftr.h"
#include <string.h>

static DspNode make_node(uint8_t kind, int8_t in_a, int8_t in_b, int8_t out_b) {
    DspNode n;
    memset(&n, 0, sizeof(n));
    n.kind = kind;
    n.in_bus_a = in_a;
    n.in_bus_b = in_b;
    n.out_bus = out_b;
    return n;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    DspGraphVM* vm = (DspGraphVM*)glorp_malloc(sizeof(DspGraphVM));
    float* delay_buf = (float*)glorp_calloc(DSP_DELAY_CAP, sizeof(float));
    kiss_fftr_cfg fft_cfg = kiss_fftr_alloc(DSP_BLOCK_SIZE, 0, NULL, NULL);
    kiss_fft_cpx* fft_out = (kiss_fft_cpx*)glorp_malloc(sizeof(kiss_fft_cpx) * (DSP_BLOCK_SIZE / 2 + 1));
    if (!vm || !delay_buf || !fft_cfg || !fft_out) return 0xDEAD0001ULL;

    graph_vm_init(vm);

    // Add nodes in intentionally scrambled order to exercise topological sort!
    // Buses:
    // 0: saw1, 1: saw2, 2: mix_osc, 3: sub_sin, 4: mix_all, 5: adsr_env,
    // 6: filtered, 7: vca_out, 8: delayed, 9: master_out

    DspNode softclip = make_node(DSP_NODE_SOFTCLIP, 8, -1, 9);
    int id_clip = graph_vm_add_node(vm, &softclip);

    DspNode delay = make_node(DSP_NODE_DELAY, 7, -1, 8);
    delay.delay_buf = delay_buf;
    delay.delay_samples = 960; // 20 ms @ 48kHz
    delay.feedback = 0.35f;
    delay.wet_mix = 0.30f;
    int id_delay = graph_vm_add_node(vm, &delay);

    DspNode vca = make_node(DSP_NODE_VCA_MUL, 6, 5, 7);
    int id_vca = graph_vm_add_node(vm, &vca);

    DspNode lpf = make_node(DSP_NODE_BIQUAD, 4, 5, 6);
    lpf.cutoff_hz = 1600.0f;
    lpf.q_res = 2.4f;
    dsp_biquad_update_lpf(&lpf, lpf.cutoff_hz, lpf.q_res);
    int id_lpf = graph_vm_add_node(vm, &lpf);

    DspNode adsr = make_node(DSP_NODE_ADSR, -1, -1, 5);
    adsr.gate = 1;
    adsr.attack_inc = 0.004f;
    adsr.decay_mul = 0.9992f;
    adsr.sustain_lvl = 0.55f;
    adsr.release_mul = 0.9985f;
    int id_adsr = graph_vm_add_node(vm, &adsr);

    DspNode mix2 = make_node(DSP_NODE_MIX_SUM, 2, 3, 4);
    int id_mix2 = graph_vm_add_node(vm, &mix2);

    DspNode mix1 = make_node(DSP_NODE_MIX_SUM, 0, 1, 2);
    int id_mix1 = graph_vm_add_node(vm, &mix1);

    DspNode sub = make_node(DSP_NODE_OSC_SIN, -1, -1, 3);
    sub.freq_hz = 110.0f;
    sub.amp = 0.45f;
    int id_sub = graph_vm_add_node(vm, &sub);

    DspNode saw2 = make_node(DSP_NODE_OSC_SAW, -1, -1, 1);
    saw2.freq_hz = 221.4f;
    saw2.amp = 0.35f;
    int id_saw2 = graph_vm_add_node(vm, &saw2);

    DspNode saw1 = make_node(DSP_NODE_OSC_SAW, -1, -1, 0);
    saw1.freq_hz = 220.0f;
    saw1.amp = 0.40f;
    int id_saw1 = graph_vm_add_node(vm, &saw1);

    (void)id_clip; (void)id_delay; (void)id_vca; (void)id_mix2; (void)id_mix1;

    vm->master_bus = 9;
    if (!graph_vm_compile(vm)) return 0xDEAD0002ULL;

    uint64_t h = glorp_fnv1a64_init();
    const float notes[4] = { 110.0f, 146.83f, 164.81f, 130.81f };

    for (uint32_t q = 0; q < 160; ++q) {
        // Trigger new note every 40 quanta; release gate at q%40 == 28
        if ((q % 40) == 0) {
            float f = notes[(q / 40) & 3];
            vm->nodes[id_sub].freq_hz = f;
            vm->nodes[id_saw1].freq_hz = f * 2.0f;
            vm->nodes[id_saw2].freq_hz = f * 2.008f;
            vm->nodes[id_adsr].gate = 1;
        } else if ((q % 40) == 28) {
            vm->nodes[id_adsr].gate = 0;
        }

        // Mid-stream live-patching at quantum 80: bypass filter CV & route bus 4->7->8->9 cleanly
        if (q == 80) {
            vm->nodes[id_lpf].cutoff_hz = 2800.0f;
            vm->nodes[id_lpf].q_res = 1.4f;
            vm->nodes[id_delay].delay_samples = 640;
            if (!graph_vm_compile(vm)) return 0xDEAD0003ULL;
        }

        graph_vm_process_quantum(vm);

        // Quantize master bus PCM samples to 16-bit signed integers for hash
        const float* out = vm->buses[vm->master_bus].samples;
        for (int s = 0; s < DSP_BLOCK_SIZE; s += 8) {
            int32_t qsample = (int32_t)(out[s] * 32767.0f);
            h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)qsample);
        }

        // Every 16 quanta, run KissFFT 128-pt real FFT on master output bus
        if ((q & 15) == 15) {
            kiss_fftr(fft_cfg, out, fft_out);
            float low_e = 0.0f, high_e = 0.0f;
            for (int k = 1; k <= 16; ++k) {
                low_e += fft_out[k].r * fft_out[k].r + fft_out[k].i * fft_out[k].i;
            }
            for (int k = 17; k <= 64; ++k) {
                high_e += fft_out[k].r * fft_out[k].r + fft_out[k].i * fft_out[k].i;
            }
            h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)(low_e * 100.0f));
            h = glorp_fnv1a64_u64(h, (uint64_t)(uint32_t)(high_e * 100.0f));
        }
    }

    h = glorp_fnv1a64_u64(h, vm->quanta_rendered);
    h = glorp_fnv1a64_u64(h, vm->opcodes_executed);
    return h;
}
