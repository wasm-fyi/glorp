module mux_gen;

import ts_sync;
import psi;

const uint STREAM_BUF_CAP = 32768;

struct MuxStream {
    char[STREAM_BUF_CAP] data;
    uint len;
    char[4] cc;
    uint expected_video_bytes;
    uint expected_audio_bytes;
    uint expected_video_frames;
    uint expected_audio_frames;
}

fn void put_byte(MuxStream* m, char b) @inline {
    if (m.len < STREAM_BUF_CAP) {
        m.data[m.len++] = b;
    }
}

fn void encode_pes_ts(char* dst, char prefix, ulong ts) {
    dst[0] = (char)(((ulong)prefix << 4) | (((ts >> 30) & 0x07) << 1) | 1);
    dst[1] = (char)((ts >> 22) & 0xFF);
    dst[2] = (char)((((ts >> 15) & 0x7F) << 1) | 1);
    dst[3] = (char)((ts >> 7) & 0xFF);
    dst[4] = (char)(((ts & 0x7F) << 1) | 1);
}

fn void emit_ts_packet(MuxStream* m, ushort pid, bool pusi, char* payload, uint plen,
                       bool with_pcr, ulong pcr_val, uint cc_slot) {
    char[ts_sync::TS_PKT_SIZE] pkt;
    for (uint i = 0; i < ts_sync::TS_PKT_SIZE; i++) pkt[i] = 0xFF;

    char cc = m.cc[cc_slot] & 0x0F;
    m.cc[cc_slot] = (cc + 1) & 0x0F;

    uint max_payload = 184;
    uint af_extra = 0;
    if (with_pcr) {
        af_extra = 8; // 1B af_len + 1B flags + 6B PCR
        max_payload = 176;
    }
    uint take = plen < max_payload ? plen : max_payload;
    uint stuff = max_payload - take;
    bool need_af = with_pcr || (stuff > 0);

    pkt[0] = 0x47;
    pkt[1] = (char)((pusi ? 0x40 : 0x00) | ((pid >> 8) & 0x1F));
    pkt[2] = (char)(pid & 0xFF);
    pkt[3] = (char)((need_af ? 0x30 : 0x10) | cc);

    uint pos = 4;
    if (need_af) {
        uint af_len = (af_extra > 0 ? af_extra - 1 : 0) + stuff;
        if (!with_pcr && stuff > 0) {
            af_len = stuff - 1;
        }
        pkt[4] = (char)af_len;
        pos = 5;
        if (af_len > 0) {
            pkt[5] = with_pcr ? 0x10 : 0x00;
            pos = 6;
            if (with_pcr) {
                pkt[6]  = (char)((pcr_val >> 25) & 0xFF);
                pkt[7]  = (char)((pcr_val >> 17) & 0xFF);
                pkt[8]  = (char)((pcr_val >> 9) & 0xFF);
                pkt[9]  = (char)((pcr_val >> 1) & 0xFF);
                pkt[10] = (char)(((pcr_val & 1) << 7) | 0x7E);
                pkt[11] = 0x00;
                pos = 12;
            }
            while (pos < ts_sync::TS_PKT_SIZE - take) {
                pkt[pos++] = 0xFF;
            }
        }
    }

    for (uint i = 0; i < take; i++) {
        pkt[pos + i] = payload[i];
    }
    for (uint i = 0; i < ts_sync::TS_PKT_SIZE; i++) {
        put_byte(m, pkt[i]);
    }
}

fn void emit_pat(MuxStream* m, ushort pmt_pid) {
    char[20] sec;
    sec[0] = 0x00; // pointer_field
    sec[1] = 0x00; // table_id = PAT
    sec[2] = 0xB0;
    sec[3] = 13;   // section_length
    sec[4] = 0x00; sec[5] = 0x01; // TS ID
    sec[6] = 0xC1;
    sec[7] = 0x00; sec[8] = 0x00;
    sec[9]  = 0x00; sec[10] = 0x01; // program 1
    sec[11] = (char)(0xE0 | ((pmt_pid >> 8) & 0x1F));
    sec[12] = (char)(pmt_pid & 0xFF);
    uint crc = psi::mpeg2_crc32(&sec[1], 12);
    sec[13] = (char)((crc >> 24) & 0xFF);
    sec[14] = (char)((crc >> 16) & 0xFF);
    sec[15] = (char)((crc >> 8) & 0xFF);
    sec[16] = (char)(crc & 0xFF);
    emit_ts_packet(m, psi::PID_PAT, true, &sec[0], 17, false, 0, 0);
}

fn void emit_pmt(MuxStream* m, ushort pmt_pid, ushort vid_pid, ushort aud_pid) {
    char[32] sec;
    sec[0] = 0x00; // pointer_field
    sec[1] = 0x02; // table_id = PMT
    sec[2] = 0xB0;
    sec[3] = 23;   // section_length
    sec[4] = 0x00; sec[5] = 0x01; // program 1
    sec[6] = 0xC1;
    sec[7] = 0x00; sec[8] = 0x00;
    sec[9]  = (char)(0xE0 | ((vid_pid >> 8) & 0x1F)); // PCR PID = video
    sec[10] = (char)(vid_pid & 0xFF);
    sec[11] = 0xF0; sec[12] = 0x00; // program_info_length = 0
    // Elementary stream 1: H.264
    sec[13] = psi::STREAM_TYPE_H264_AVC;
    sec[14] = (char)(0xE0 | ((vid_pid >> 8) & 0x1F));
    sec[15] = (char)(vid_pid & 0xFF);
    sec[16] = 0xF0; sec[17] = 0x00;
    // Elementary stream 2: AAC
    sec[18] = psi::STREAM_TYPE_AAC_ADTS;
    sec[19] = (char)(0xE0 | ((aud_pid >> 8) & 0x1F));
    sec[20] = (char)(aud_pid & 0xFF);
    sec[21] = 0xF0; sec[22] = 0x00;

    uint crc = psi::mpeg2_crc32(&sec[1], 22);
    sec[23] = (char)((crc >> 24) & 0xFF);
    sec[24] = (char)((crc >> 16) & 0xFF);
    sec[25] = (char)((crc >> 8) & 0xFF);
    sec[26] = (char)(crc & 0xFF);
    emit_ts_packet(m, pmt_pid, true, &sec[0], 27, false, 0, 1);
}

fn void emit_pes_frame(MuxStream* m, ushort pid, char stream_id, uint cc_slot,
                       ulong pts, ulong dts, bool has_dts, bool send_pcr,
                       uint es_len, uint seed) {
    char[1024] pes_buf;
    uint hdr_len = has_dts ? 19 : 14;
    uint total = hdr_len + es_len;
    uint pes_plen = total > 6 ? (total - 6) : 0;
    if (stream_id == 0xE0) pes_plen = 0; // unbounded video PES

    pes_buf[0] = 0x00; pes_buf[1] = 0x00; pes_buf[2] = 0x01;
    pes_buf[3] = stream_id;
    pes_buf[4] = (char)((pes_plen >> 8) & 0xFF);
    pes_buf[5] = (char)(pes_plen & 0xFF);
    pes_buf[6] = 0x80;
    pes_buf[7] = has_dts ? 0xC0 : 0x80;
    pes_buf[8] = has_dts ? 10 : 5;
    encode_pes_ts(&pes_buf[9], has_dts ? 3 : 2, pts);
    if (has_dts) {
        encode_pes_ts(&pes_buf[14], 1, dts);
    }

    // Fill deterministic elementary stream payload (H.264 Annex-B or ADTS)
    if (stream_id == 0xE0 && es_len >= 6) {
        pes_buf[hdr_len + 0] = 0x00;
        pes_buf[hdr_len + 1] = 0x00;
        pes_buf[hdr_len + 2] = 0x00;
        pes_buf[hdr_len + 3] = 0x01;
        pes_buf[hdr_len + 4] = (seed & 3) == 0 ? 0x65 : 0x41; // IDR or non-IDR slice
        for (uint i = 5; i < es_len; i++) {
            pes_buf[hdr_len + i] = (char)((seed * 31 + i * 17) ^ (i >> 2));
        }
    } else {
        for (uint i = 0; i < es_len; i++) {
            pes_buf[hdr_len + i] = (char)((seed * 23 + i * 13) ^ 0x5A);
        }
    }

    uint off = 0;
    bool first = true;
    while (off < total) {
        uint max_p = (first && send_pcr) ? 176 : 184;
        uint chunk = (total - off) < max_p ? (total - off) : max_p;
        emit_ts_packet(m, pid, first, &pes_buf[off], chunk, first && send_pcr, dts, cc_slot);
        off += chunk;
        first = false;
    }
}

fn void generate_ts_stream(MuxStream* m) {
    m.len = 0;
    for (uint i = 0; i < 4; i++) m.cc[i] = 0;
    m.expected_video_bytes = 0;
    m.expected_audio_bytes = 0;
    m.expected_video_frames = 0;
    m.expected_audio_frames = 0;

    const ushort PMT_PID = 0x0100;
    const ushort VID_PID = 0x0101;
    const ushort AUD_PID = 0x0102;

    // 1. Leading unaligned garbage before first 0x47 sync acquisition
    for (uint i = 0; i < 73; i++) {
        put_byte(m, (char)((i * 29 + 7) & 0x3F)); // avoid accidental 0x47 cluster
    }

    // 2. Initial PAT + PMT + 3 packets to let SyncRing lock immediately
    emit_pat(m, PMT_PID);
    emit_pmt(m, PMT_PID, VID_PID, AUD_PID);

    char[184] null_pay;
    for (uint i = 0; i < 184; i++) null_pay[i] = 0xFF;

    for (uint f = 0; f < 16; f++) {
        if (f == 8) {
            // Re-emit PAT/PMT mid-stream
            emit_pat(m, PMT_PID);
            emit_pmt(m, PMT_PID, VID_PID, AUD_PID);
        }

        ulong dts = (ulong)f * 3000 + 90000;
        ulong pts = dts + (ulong)((f & 1) == 1 ? 3000 : 0);
        uint ves_len = 340 + ((f * 73) & 255);
        emit_pes_frame(m, VID_PID, 0xE0, 2, pts, dts, true, (f & 1) == 0, ves_len, f + 1);
        m.expected_video_bytes += ves_len;
        m.expected_video_frames++;

        if ((f & 1) == 0) {
            uint aes_len = 160 + ((f * 19) & 63);
            emit_pes_frame(m, AUD_PID, 0xC0, 3, dts, dts, false, false, aes_len, f + 100);
            m.expected_audio_bytes += aes_len;
            m.expected_audio_frames++;
        }

        if (f == 6) {
            // Inject null padding and then simulate a 19-byte transport sync slip
            emit_ts_packet(m, psi::PID_NULL, false, &null_pay[0], 184, false, 0, 0);
            for (uint g = 0; g < 19; g++) {
                put_byte(m, (char)(0x90 + g));
            }
            // Emit PAT/PMT right after slip so sync-lock re-acquires cleanly on 3x 0x47
            emit_pat(m, PMT_PID);
            emit_pmt(m, PMT_PID, VID_PID, AUD_PID);
        }
    }
}
