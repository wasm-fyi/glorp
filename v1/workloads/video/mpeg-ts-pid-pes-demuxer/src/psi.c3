module psi;

const uint PID_PAT  = 0x0000;
const uint PID_NULL = 0x1FFF;

const char STREAM_TYPE_AAC_ADTS = 0x0F;
const char STREAM_TYPE_H264_AVC = 0x1B;

struct PsiState {
    ushort pmt_pid;
    ushort pcr_pid;
    ushort video_pid;
    ushort audio_pid;
    bool pat_valid;
    bool pmt_valid;
    uint crc_errors;
}

fn void psi_init(PsiState* p) {
    p.pmt_pid = 0xFFFF;
    p.pcr_pid = 0xFFFF;
    p.video_pid = 0xFFFF;
    p.audio_pid = 0xFFFF;
    p.pat_valid = false;
    p.pmt_valid = false;
    p.crc_errors = 0;
}

// ISO/IEC 13818-1 MPEG-2 CRC-32 (poly 0x04C11DB7, MSB-first, init 0xFFFFFFFF)
fn uint mpeg2_crc32(char* data, uint len) {
    uint crc = 0xFFFFFFFF;
    for (uint i = 0; i < len; i++) {
        crc ^= ((uint)data[i]) << 24;
        for (int b = 0; b < 8; b++) {
            if ((crc & 0x80000000) != 0) {
                crc = (crc << 1) ^ 0x04C11DB7;
            } else {
                crc <<= 1;
            }
        }
    }
    return crc;
}

fn ushort read_be16(char* p) @inline {
    return ((ushort)p[0] << 8) | (ushort)p[1];
}

fn uint read_be32(char* p) @inline {
    return ((uint)p[0] << 24) | ((uint)p[1] << 16) | ((uint)p[2] << 8) | (uint)p[3];
}

fn void parse_psi_section(PsiState* st, ushort pid, char* payload, uint len, bool pusi) {
    if (!pusi || len < 4) return;
    uint pointer = (uint)payload[0];
    if (1 + pointer + 3 > len) return;

    char* sec = payload + 1 + pointer;
    uint sec_avail = len - (1 + pointer);

    char table_id = sec[0];
    ushort slen_raw = read_be16(sec + 1);
    uint section_len = (uint)(slen_raw & 0x0FFF);
    uint total_len = 3 + section_len;
    if (section_len < 9 || total_len > sec_avail) return;

    // Verify MPEG-2 CRC32 over section excluding 4-byte CRC trailer
    uint calc_crc = mpeg2_crc32(sec, total_len - 4);
    uint stored_crc = read_be32(sec + total_len - 4);
    if (calc_crc != stored_crc) {
        st.crc_errors++;
        return;
    }

    if (pid == PID_PAT && table_id == 0x00) {
        // PAT entries start at offset 8, end before 4-byte CRC
        uint pos = 8;
        while (pos + 4 <= total_len - 4) {
            ushort prog_num = read_be16(sec + pos);
            ushort pmt = read_be16(sec + pos + 2) & 0x1FFF;
            if (prog_num != 0) {
                st.pmt_pid = pmt;
                st.pat_valid = true;
                break;
            }
            pos += 4;
        }
    } else if (st.pat_valid && pid == st.pmt_pid && table_id == 0x02) {
        if (total_len < 16) return;
        st.pcr_pid = read_be16(sec + 8) & 0x1FFF;
        uint prog_info_len = (uint)(read_be16(sec + 10) & 0x0FFF);
        uint pos = 12 + prog_info_len;
        while (pos + 5 <= total_len - 4) {
            char stype = sec[pos];
            ushort epid = read_be16(sec + pos + 1) & 0x1FFF;
            uint es_info_len = (uint)(read_be16(sec + pos + 3) & 0x0FFF);
            if (stype == STREAM_TYPE_H264_AVC) {
                st.video_pid = epid;
            } else if (stype == STREAM_TYPE_AAC_ADTS) {
                st.audio_pid = epid;
            }
            pos += 5 + es_info_len;
        }
        st.pmt_valid = (st.video_pid != 0xFFFF);
    }
}
