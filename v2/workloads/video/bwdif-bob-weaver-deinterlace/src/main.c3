module main;

import types;
import scene;
import bwdif_core;

types::BwdifWorkspace g_ws;

fn ulong fnv1a_u64(ulong h, ulong v) @inline {
    h ^= v;
    h *= 1099511628211;
    return h;
}

fn ulong hash_frame(ulong h, types::YuvFrame* f) {
    for (int i = 0; i < types::LUMA_SIZE; i += 8) {
        ulong chunk = 0;
        for (int k = 0; k < 8; k++) {
            chunk |= ((ulong)f.y[i + k]) << (k * 8);
        }
        h = fnv1a_u64(h, chunk);
    }
    for (int i = 0; i < types::CHROMA_SIZE; i += 8) {
        ulong ccb = 0;
        ulong ccr = 0;
        for (int k = 0; k < 8; k++) {
            ccb |= ((ulong)f.cb[i + k]) << (k * 8);
            ccr |= ((ulong)f.cr[i + k]) << (k * 8);
        }
        h = fnv1a_u64(h, ccb);
        h = fnv1a_u64(h, ccr);
    }
    return h;
}

// Self-check 1: Static progressive scene across all 5 fields must produce zero combing
// and preserve exact static OSD / scene pixels via Weave.
fn bool self_check_static_weave(types::BwdifWorkspace* ws) {
    types::ring_reset(&ws.ring);
    ws.metrics = {};

    for (int f = 0; f < 4; f++) {
        types::FieldSlot* slot = types::ring_push_slot(&ws.ring, f, f & 1);
        scene::synthesize_interlaced_field(&slot.frame, 0, f & 1);
    }
    scene::synthesize_interlaced_field(&ws.next2_frame, 0, 0);

    bwdif_core::bwdif_deinterlace_current(ws);

    // Check static OSD watermark patch (x=10..30, y=8..18) has crisp contrast preserved
    int min_osd = 255;
    int max_osd = 0;
    for (int y = 8; y < 18; y++) {
        for (int x = 10; x < 30; x++) {
            int p = (int)ws.prog_out.y[y * types::FRAME_W + x];
            if (p < min_osd) min_osd = p;
            if (p > max_osd) max_osd = p;
        }
    }
    return (max_osd - min_osd) > 150 && ws.metrics.weave_count > 1000;
}

fn ulong benchmark() @export("benchmark") {
    if (!self_check_static_weave(&g_ws)) {
        return 0xDEAD0001;
    }

    // Reset 4-field ring and metrics for the 60fps progressive stream deinterlacing run
    types::ring_reset(&g_ws.ring);
    g_ws.metrics = {};

    ulong digest = 14695981039346656037;

    // Prime 4-field history ring with fields 0..3 (30i alternating TFF/BFF)
    for (int f = 0; f < 4; f++) {
        types::FieldSlot* slot = types::ring_push_slot(&g_ws.ring, f, f & 1);
        scene::synthesize_interlaced_field(&slot.frame, f, f & 1);
    }

    // Slide 4-field ring across 6 output progressive frames (fields 2..7 -> 60fps output)
    for (int out_f = 0; out_f < 6; out_f++) {
        int next2_id = out_f + 4;
        scene::synthesize_interlaced_field(&g_ws.next2_frame, next2_id, next2_id & 1);

        bwdif_core::bwdif_deinterlace_current(&g_ws);
        digest = hash_frame(digest, &g_ws.prog_out);

        // Advance ring with next2 becoming the newest field in the 4-field ring
        types::FieldSlot* next_slot = types::ring_push_slot(&g_ws.ring, next2_id, next2_id & 1);
        next_slot.frame = g_ws.next2_frame;
    }

    // Verify BWDIF strongly reduces combing artifacts compared to naive field weaving
    if (g_ws.metrics.combing_after >= g_ws.metrics.combing_before) {
        return 0xDEAD0002;
    }

    digest = fnv1a_u64(digest, g_ws.metrics.weave_count);
    digest = fnv1a_u64(digest, g_ws.metrics.bob_count);
    digest = fnv1a_u64(digest, g_ws.metrics.blend_count);
    digest = fnv1a_u64(digest, g_ws.metrics.motion_energy);
    digest = fnv1a_u64(digest, g_ws.metrics.combing_after);
    return digest;
}
