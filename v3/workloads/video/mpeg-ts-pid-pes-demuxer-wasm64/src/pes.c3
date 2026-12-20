module pes;

import ts_sync;
import psi;

const uint MAX_PES_SLOTS = 4;
const uint PES_BUF_CAP   = 2048;

struct PesSlot {
    ushort pid;
    bool active;
    char last_cc;
    bool has_cc;
    uint cc_errors;

    char[PES_BUF_CAP] buf;
    uint len;
    bool capturing;

    uint frames_emitted;
    ulong last_pts;
    ulong last_dts;
    ulong pcr_base;
    ulong hash_accum;
    uint total_es_bytes;
}

struct TsDemuxer {
    SyncRing ring;
    PsiState psi;
    PesSlot[MAX_PES_SLOTS] slots;
    uint num_slots;
    uint total_packets;
    uint null_packets;
}

fn ulong fnv1a64_bytes(ulong h, char* data, uint len) {
    for (uint i = 0; i < len; i++) {
        h ^= (ulong)data[i];
        h *= 1099511628211;
    }
    return h;
}

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn void demuxer_init(TsDemuxer* d) {
    ts_sync::ring_init(&d.ring);
    psi::psi_init(&d.psi);
    d.num_slots = 0;
    d.total_packets = 0;
    d.null_packets = 0;
    for (uint i = 0; i < MAX_PES_SLOTS; i++) {
        d.slots[i].pid = 0xFFFF;
        d.slots[i].active = false;
        d.slots[i].has_cc = false;
        d.slots[i].cc_errors = 0;
        d.slots[i].len = 0;
        d.slots[i].capturing = false;
        d.slots[i].frames_emitted = 0;
        d.slots[i].last_pts = 0;
        d.slots[i].last_dts = 0;
        d.slots[i].pcr_base = 0;
        d.slots[i].hash_accum = 14695981039346656037;
        d.slots[i].total_es_bytes = 0;
    }
}

fn PesSlot* find_or_add_slot(TsDemuxer* d, ushort pid) {
    for (uint i = 0; i < d.num_slots; i++) {
        if (d.slots[i].pid == pid) return &d.slots[i];
    }
    if (d.num_slots >= MAX_PES_SLOTS) return null;
    PesSlot* s = &d.slots[d.num_slots++];
    s.pid = pid;
    s.active = true;
    return s;
}

fn ulong decode_pes_ts(char* p) {
    ulong b0 = (ulong)((p[0] >> 1) & 0x07);
    ulong b1 = ((ulong)p[1] << 7) | (ulong)(p[2] >> 1);
    ulong b2 = ((ulong)p[3] << 7) | (ulong)(p[4] >> 1);
    return (b0 << 30) | (b1 << 15) | b2;
}

fn void flush_pes_slot(PesSlot* s) {
    if (!s.capturing || s.len < 9) {
        s.len = 0;
        s.capturing = false;
        return;
    }

    // Verify PES packet_start_code_prefix 0x00 0x00 0x01
    if (s.buf[0] != 0x00 || s.buf[1] != 0x00 || s.buf[2] != 0x01) {
        s.len = 0;
        s.capturing = false;
        return;
    }

    char stream_id = s.buf[3];
    char pts_dts_flags = (s.buf[7] >> 6) & 0x03;
    uint hdr_data_len = (uint)s.buf[8];
    uint es_start = 9 + hdr_data_len;
    if (es_start > s.len) {
        s.len = 0;
        s.capturing = false;
        return;
    }

    ulong pts = s.last_pts;
    ulong dts = s.last_dts;
    if ((pts_dts_flags & 0x02) != 0 && s.len >= 14) {
        pts = decode_pes_ts(&s.buf[9]);
        dts = pts;
        if (pts_dts_flags == 0x03 && s.len >= 19) {
            dts = decode_pes_ts(&s.buf[14]);
        }
    }
    s.last_pts = pts;
    s.last_dts = dts;

    uint es_len = s.len - es_start;
    s.total_es_bytes += es_len;
    s.frames_emitted++;
    s.hash_accum = fnv1a64_u64(s.hash_accum, ((ulong)stream_id << 48) | ((ulong)es_len << 32) | (pts & 0xFFFFFFFF));
    s.hash_accum = fnv1a64_bytes(s.hash_accum, &s.buf[es_start], es_len);

    s.len = 0;
    s.capturing = false;
}

fn void process_packet(TsDemuxer* d, char* pkt) {
    d.total_packets++;
    bool tei = (pkt[1] & 0x80) != 0;
    if (tei) return;

    bool pusi = (pkt[1] & 0x40) != 0;
    ushort pid = (((ushort)pkt[1] & 0x1F) << 8) | (ushort)pkt[2];
    char afc = (pkt[3] >> 4) & 0x03;
    char cc = pkt[3] & 0x0F;

    if (pid == psi::PID_NULL) {
        d.null_packets++;
        return;
    }

    uint pos = 4;
    bool has_pcr = false;
    ulong pcr_val = 0;

    if (afc == 2 || afc == 3) {
        uint af_len = (uint)pkt[4];
        pos = 5 + af_len;
        if (pos > ts_sync::TS_PKT_SIZE) return;
        if (af_len >= 7 && (pkt[5] & 0x10) != 0) {
            has_pcr = true;
            pcr_val = ((ulong)pkt[6] << 25) | ((ulong)pkt[7] << 17) |
                      ((ulong)pkt[8] << 9)  | ((ulong)pkt[9] << 1) |
                      ((ulong)(pkt[10] >> 7) & 1);
        }
    }

    bool has_payload = (afc == 1 || afc == 3);
    if (!has_payload || pos >= ts_sync::TS_PKT_SIZE) return;

    char* payload = pkt + pos;
    uint plen = ts_sync::TS_PKT_SIZE - pos;

    // Dispatch PSI (PAT / PMT)
    if (pid == psi::PID_PAT || (d.psi.pat_valid && pid == d.psi.pmt_pid)) {
        psi::parse_psi_section(&d.psi, pid, payload, plen, pusi);
        return;
    }

    // Filter elementary streams discovered via PMT
    if (!d.psi.pmt_valid) return;
    if (pid != d.psi.video_pid && pid != d.psi.audio_pid) return;

    PesSlot* slot = find_or_add_slot(d, pid);
    if (slot == null) return;

    if (has_pcr) {
        slot.pcr_base = pcr_val;
    }

    if (slot.has_cc) {
        char expected_cc = (slot.last_cc + 1) & 0x0F;
        if (cc != expected_cc) {
            slot.cc_errors++;
        }
    }
    slot.last_cc = cc;
    slot.has_cc = true;

    if (pusi) {
        if (slot.capturing) {
            flush_pes_slot(slot);
        }
        slot.capturing = true;
        slot.len = 0;
    }

    if (slot.capturing) {
        uint room = PES_BUF_CAP - slot.len;
        uint cp = plen < room ? plen : room;
        for (uint i = 0; i < cp; i++) {
            slot.buf[slot.len + i] = payload[i];
        }
        slot.len += cp;
    }
}

fn void demuxer_feed(TsDemuxer* d, char* data, uint len) {
    uint off = 0;
    char[ts_sync::TS_PKT_SIZE] pkt;
    while (off < len) {
        uint pushed = ts_sync::ring_push(&d.ring, data + off, len - off);
        off += pushed;
        while (ts_sync::ring_next_packet(&d.ring, &pkt[0])) {
            process_packet(d, &pkt[0]);
        }
    }
}

fn void demuxer_flush(TsDemuxer* d) {
    for (uint i = 0; i < d.num_slots; i++) {
        if (d.slots[i].capturing) {
            flush_pes_slot(&d.slots[i]);
        }
    }
}
