module main;

import wire_primitives;
import field_table;
import frame_codec;

extern(C) @nogc nothrow:

enum size_t WIRE_CAP = 65536;
private __gshared ubyte[WIRE_CAP] g_wire;
private __gshared ubyte[1024] g_tmp_payload;
private __gshared ubyte[512] g_tmp_table;
private __gshared ubyte[512] g_tmp_nested;
private __gshared AmqpDemux g_demux;

private void build_nested_headers(WireWriter* out_w, uint seq_id, ushort ch_id) {
    // Nested table inside "x-routing-meta"
    WireWriter nw = WireWriter(g_tmp_nested.ptr, g_tmp_nested.length, 0, false);
    ft_put_kv_short_longstr(&nw, "region", (ch_id & 1) ? "us-east-1" : "eu-west-1");
    ft_put_kv_i32(&nw, "shard", cast(int)(seq_id % 16));
    ft_put_kv_bool(&nw, "trace", (seq_id & 3) == 0);

    WireWriter tw = WireWriter(g_tmp_table.ptr, g_tmp_table.length, 0, false);
    ft_put_kv_short_longstr(&tw, "x-dead-letter-exchange", "dlx.events");
    ft_put_kv_i32(&tw, "x-attempt", cast(int)((seq_id % 4) + 1));
    ft_put_kv_u64(&tw, "x-trace-id", 0x9E3779B97F4A7C15UL ^ (cast(ulong)seq_id * 1315423911UL));
    tw.put_cstr_short("x-routing-meta");
    tw.put_u8('F');
    tw.put_u32(cast(uint)nw.pos);
    tw.put_bytes(g_tmp_nested.ptr, nw.pos);

    out_w.put_u32(cast(uint)tw.pos);
    out_w.put_bytes(g_tmp_table.ptr, tw.pos);
}

private size_t synthesize_amqp_capture() {
    WireWriter w = WireWriter(g_wire.ptr, WIRE_CAP, 0, false);

    // 1. AMQP 0-9-1 protocol header
    const(ubyte)[8] proto = ['A', 'M', 'Q', 'P', 0, 0, 9, 1];
    w.put_bytes(proto.ptr, 8);

    // 2. Connection.Start, Tune, Open on channel 0
    {
        WireWriter pw = WireWriter(g_tmp_payload.ptr, g_tmp_payload.length, 0, false);
        pw.put_u16(CLASS_CONNECTION);
        pw.put_u16(10); // Start
        pw.put_u8(0); pw.put_u8(9);
        build_nested_headers(&pw, 0, 0);
        amqp_emit_frame(&w, FRAME_METHOD, 0, g_tmp_payload.ptr, cast(uint)pw.pos);

        pw.pos = 0;
        pw.put_u16(CLASS_CONNECTION);
        pw.put_u16(30); // Tune
        pw.put_u16(16);
        pw.put_u32(131072);
        pw.put_u16(30);
        amqp_emit_frame(&w, FRAME_METHOD, 0, g_tmp_payload.ptr, cast(uint)pw.pos);

        pw.pos = 0;
        pw.put_u16(CLASS_CONNECTION);
        pw.put_u16(40); // Open
        pw.put_cstr_short("/prod");
        amqp_emit_frame(&w, FRAME_METHOD, 0, g_tmp_payload.ptr, cast(uint)pw.pos);
    }

    // 3. Open channels 1..8, configure Qos + Queue.Declare
    for (ushort ch = 1; ch <= 8; ch++) {
        WireWriter pw = WireWriter(g_tmp_payload.ptr, g_tmp_payload.length, 0, false);
        pw.put_u16(CLASS_CHANNEL);
        pw.put_u16(10); // Channel.Open
        pw.put_cstr_short("");
        amqp_emit_frame(&w, FRAME_METHOD, ch, g_tmp_payload.ptr, cast(uint)pw.pos);

        pw.pos = 0;
        pw.put_u16(CLASS_BASIC);
        pw.put_u16(10); // Basic.Qos
        pw.put_u32(65536);
        pw.put_u16(8);
        pw.put_u8(0);
        amqp_emit_frame(&w, FRAME_METHOD, ch, g_tmp_payload.ptr, cast(uint)pw.pos);

        pw.pos = 0;
        pw.put_u16(CLASS_QUEUE);
        pw.put_u16(10); // Queue.Declare
        pw.put_u16(0);
        pw.put_cstr_short("orders.ingest");
        pw.put_u8(0x02); // durable
        build_nested_headers(&pw, ch, ch);
        amqp_emit_frame(&w, FRAME_METHOD, ch, g_tmp_payload.ptr, cast(uint)pw.pos);
    }

    // 4. Interleaved multiplexed Basic.Deliver -> Header -> multi-chunk Body across channels 1..8
    // Emit in interleaved rounds so channels hold concurrent partial state!
    enum int ROUNDS = 8;
    ubyte[240] body_chunk;
    ulong[9] next_dtag;
    for (int i = 0; i < 9; i++) next_dtag[i] = 1;

    for (int round = 0; round < ROUNDS; round++) {
        // Phase A: Send Basic.Deliver method frame on all 8 channels
        for (ushort ch = 1; ch <= 8; ch++) {
            WireWriter pw = WireWriter(g_tmp_payload.ptr, g_tmp_payload.length, 0, false);
            pw.put_u16(CLASS_BASIC);
            pw.put_u16(60); // Deliver
            pw.put_cstr_short("ctag-worker");
            pw.put_u64(next_dtag[ch]++);
            pw.put_u8((round & 1) ? 1 : 0);
            pw.put_cstr_short("events.topic");
            pw.put_cstr_short("orders.created");
            amqp_emit_frame(&w, FRAME_METHOD, ch, g_tmp_payload.ptr, cast(uint)pw.pos);
        }

        // Phase B: Send Content-Header on channels 1..8 (in reverse order to test muxing)
        for (ushort ch = 8; ch >= 1; ch--) {
            uint body_sz = 180u + ((cast(uint)round * 37u + cast(uint)ch * 29u) % 240u);
            WireWriter pw = WireWriter(g_tmp_payload.ptr, g_tmp_payload.length, 0, false);
            pw.put_u16(CLASS_BASIC);
            pw.put_u16(0); // weight
            pw.put_u64(body_sz);
            // flags: content-type(8000) | headers(2000) | delivery-mode(1000) | priority(0800) | corr-id(0400) | ts(0040)
            pw.put_u16(0xBC40);
            pw.put_cstr_short("application/octet-stream");
            build_nested_headers(&pw, cast(uint)(round * 16 + ch), ch);
            pw.put_u8(2); // persistent
            pw.put_u8(cast(ubyte)((ch + round) % 10));
            pw.put_cstr_short("corr-0001");
            pw.put_u64(1734560000UL + cast(ulong)(round * 10 + ch));
            amqp_emit_frame(&w, FRAME_HEADER, ch, g_tmp_payload.ptr, cast(uint)pw.pos);
        }

        // Emit a heartbeat on channel 0 mid-stream
        amqp_emit_frame(&w, FRAME_HEARTBEAT, 0, null, 0);

        // Phase C: Interleaved 2-fragment Content-Body frames across channels 1..8
        for (int frag = 0; frag < 2; frag++) {
            for (ushort ch = 1; ch <= 8; ch++) {
                uint body_sz = 180u + ((cast(uint)round * 37u + cast(uint)ch * 29u) % 240u);
                uint half = body_sz / 2u;
                uint seg = (frag == 0) ? half : (body_sz - half);
                for (uint b = 0; b < seg; b++) {
                    body_chunk[b] = cast(ubyte)((b * 31u + cast(uint)ch * 17u + cast(uint)round * 7u + cast(uint)frag * 53u) & 0xFFu);
                }
                amqp_emit_frame(&w, FRAME_BODY, ch, body_chunk.ptr, seg);
            }
        }

        // Phase D: Ack / Nack credit-flow updates
        for (ushort ch = 1; ch <= 8; ch++) {
            if ((round & 1) == 1 || ch <= 4) {
                WireWriter pw = WireWriter(g_tmp_payload.ptr, g_tmp_payload.length, 0, false);
                pw.put_u16(CLASS_BASIC);
                pw.put_u16((ch == 7 && round == 3) ? 120 : 80); // occasional Nack
                pw.put_u64(next_dtag[ch] - 1);
                pw.put_u8((round & 1) ? 1 : 0); // multiple=true on odd rounds
                amqp_emit_frame(&w, FRAME_METHOD, ch, g_tmp_payload.ptr, cast(uint)pw.pos);
            }
        }
    }

    return w.overflow ? 0 : w.pos;
}

ulong benchmark() {
    size_t wire_len = synthesize_amqp_capture();
    if (wire_len == 0) return 0xDEAD000400000001UL;

    amqp_demux_init(&g_demux);

    // Feed wire capture in uneven TCP segment sizes (19, 53, 127, 31...)
    size_t off = 0;
    uint seg_seed = 0x1234567u;
    while (off < wire_len) {
        seg_seed = seg_seed * 1664525u + 1013904223u;
        size_t chunk_sz = 17 + (seg_seed % 113);
        if (off + chunk_sz > wire_len) chunk_sz = wire_len - off;
        if (!amqp_feed_bytes(&g_demux, g_wire.ptr + off, chunk_sz)) {
            return 0xDEAD000400000002UL;
        }
        off += chunk_sz;
    }

    // Validate exact protocol invariants:
    // 8 rounds * 8 channels = 64 complete messages, 8 heartbeats, zero leftover rx_len
    if (!g_demux.proto_header_seen || !g_demux.connection_open) return 0xDEAD000400000003UL;
    if (g_demux.completed_messages != 64 || g_demux.heartbeat_count != 8 || g_demux.rx_len != 0) {
        return 0xDEAD000400000004UL;
    }

    ulong h = g_demux.global_digest;
    h = fnv1a64_u64(h, g_demux.ft_stats.digest);
    h = fnv1a64_u64(h, g_demux.ft_stats.entries);
    h = fnv1a64_u64(h, g_demux.ft_stats.nested_tables);
    h = fnv1a64_u64(h, g_demux.total_body_bytes);
    for (int ch = 1; ch <= 8; ch++) {
        h = fnv1a64_u64(h, g_demux.channels[ch].delivered_count);
        h = fnv1a64_u64(h, g_demux.channels[ch].acked_count);
        h = fnv1a64_u64(h, g_demux.channels[ch].nacked_count);
        h = fnv1a64_u64(h, g_demux.channels[ch].inflight_count);
        h = fnv1a64_u64(h, g_demux.channels[ch].max_inflight_seen);
    }
    return h;
}
