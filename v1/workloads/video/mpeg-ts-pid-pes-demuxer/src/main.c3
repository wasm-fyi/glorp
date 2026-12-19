module main;

import ts_sync;
import psi;
import pes;
import mux_gen;

TsDemuxer g_demux;
MuxStream g_mux;

fn uint benchmark() @export("benchmark") {
    mux_gen::generate_ts_stream(&g_mux);
    pes::demuxer_init(&g_demux);

    // Feed transport stream in irregular chunks across ring and packet boundaries
    uint[5] chunks = { 23, 41, 17, 97, 64 };
    uint pos = 0;
    uint step = 0;
    while (pos < g_mux.len) {
        uint chunk_sz = chunks[step % 5];
        if (pos + chunk_sz > g_mux.len) chunk_sz = g_mux.len - pos;
        pes::demuxer_feed(&g_demux, &g_mux.data[pos], chunk_sz);
        pos += chunk_sz;
        step++;
    }
    pes::demuxer_flush(&g_demux);

    if (!g_demux.psi.pat_valid || !g_demux.psi.pmt_valid) return 0xDEAD0001;
    if (g_demux.psi.crc_errors != 0) return 0xDEAD0002;
    if (g_demux.ring.sync_locks < 2 || g_demux.ring.sync_losses < 1) return 0xDEAD0003;
    if (g_demux.psi.video_pid != 0x0101 || g_demux.psi.audio_pid != 0x0102) return 0xDEAD0004;

    PesSlot* vslot = null;
    PesSlot* aslot = null;
    for (uint i = 0; i < g_demux.num_slots; i++) {
        if (g_demux.slots[i].pid == 0x0101) vslot = &g_demux.slots[i];
        if (g_demux.slots[i].pid == 0x0102) aslot = &g_demux.slots[i];
    }
    if (vslot == null || aslot == null) return 0xDEAD0005;
    if (vslot.frames_emitted != g_mux.expected_video_frames ||
        vslot.total_es_bytes != g_mux.expected_video_bytes) return 0xDEAD0006;
    if (aslot.frames_emitted != g_mux.expected_audio_frames ||
        aslot.total_es_bytes != g_mux.expected_audio_bytes) return 0xDEAD0007;

    ulong h = 14695981039346656037;
    h = pes::fnv1a64_u64(h, g_demux.total_packets);
    h = pes::fnv1a64_u64(h, g_demux.ring.sync_locks);
    h = pes::fnv1a64_u64(h, g_demux.ring.bytes_dropped);
    h = pes::fnv1a64_u64(h, vslot.hash_accum);
    h = pes::fnv1a64_u64(h, vslot.pcr_base);
    h = pes::fnv1a64_u64(h, aslot.hash_accum);
    h = pes::fnv1a64_u64(h, aslot.last_pts);

    return (uint)(h ^ (h >> 32));
}
