module main;

import qoi_codec;
import frame_gen;

extern(C) @nogc nothrow:

private ulong fnv1a64_bytes(ulong h, const(ubyte)* data, size_t len) {
    for (size_t i = 0; i < len; i++) {
        h ^= cast(ulong)data[i];
        h *= 1099511628211UL;
    }
    return h;
}

private ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFFu;
        h *= 1099511628211UL;
    }
    return h;
}

ulong benchmark() {
    ulong h = 14695981039346656037UL;
    QoiTagStats total_stats;
    total_stats.run_cnt = 0;
    total_stats.index_cnt = 0;
    total_stats.diff_cnt = 0;
    total_stats.luma_cnt = 0;
    total_stats.rgb_cnt = 0;
    total_stats.rgba_cnt = 0;

    uint[5] chunk_sizes = [11, 29, 7, 63, 19];
    QoiStreamDecoder dec;

    for (uint f = 0; f < 6; f++) {
        generate_qoi_test_frame(f);

        QoiTagStats st;
        size_t qlen = qoi_encode_rgba(
            &g_src_rgba[0], FRAME_W, FRAME_H, 4, 0,
            &g_qoi_buf[0], QOI_BUF_CAP, &st
        );
        if (qlen < 22) assert(0);

        total_stats.run_cnt += st.run_cnt;
        total_stats.index_cnt += st.index_cnt;
        total_stats.diff_cnt += st.diff_cnt;
        total_stats.luma_cnt += st.luma_cnt;
        total_stats.rgb_cnt += st.rgb_cnt;
        total_stats.rgba_cnt += st.rgba_cnt;

        // Streaming chunked decode
        qoi_stream_init(&dec, &g_dec_rgba[0], FRAME_RGBA_BYTES);
        size_t pos = 0;
        uint step = 0;
        while (pos < qlen) {
            size_t take = chunk_sizes[step % 5];
            if (pos + take > qlen) take = qlen - pos;
            if (!qoi_stream_feed(&dec, &g_qoi_buf[pos], take)) assert(0);
            pos += take;
            step++;
        }
        if (dec.pix_written != FRAME_W * FRAME_H || dec.width != FRAME_W || dec.height != FRAME_H) {
            assert(0);
        }

        // Verify bit-exact lossless RGBA roundtrip
        for (size_t i = 0; i < FRAME_RGBA_BYTES; i++) {
            if (g_dec_rgba[i] != g_src_rgba[i]) assert(0);
        }

        h = fnv1a64_u64(h, cast(ulong)qlen);
        h = fnv1a64_bytes(h, &g_qoi_buf[0], qlen);
        h = fnv1a64_bytes(h, &g_dec_rgba[0], FRAME_RGBA_BYTES);
    }

    // Verify all 6 QOI chunk opcodes were exercised
    if (total_stats.run_cnt == 0 || total_stats.index_cnt == 0 ||
        total_stats.diff_cnt == 0 || total_stats.luma_cnt == 0 ||
        total_stats.rgb_cnt == 0 || total_stats.rgba_cnt == 0) {
        assert(0);
    }

    h = fnv1a64_u64(h, total_stats.run_cnt);
    h = fnv1a64_u64(h, total_stats.index_cnt);
    h = fnv1a64_u64(h, total_stats.diff_cnt);
    h = fnv1a64_u64(h, total_stats.luma_cnt);
    h = fnv1a64_u64(h, total_stats.rgb_cnt);
    h = fnv1a64_u64(h, total_stats.rgba_cnt);

    return h;
}
