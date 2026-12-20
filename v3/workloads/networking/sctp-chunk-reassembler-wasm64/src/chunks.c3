module chunks;
import crc32c;

const char CHUNK_DATA         = 0;
const char CHUNK_INIT         = 1;
const char CHUNK_INIT_ACK     = 2;
const char CHUNK_SACK         = 3;
const char CHUNK_HEARTBEAT    = 4;
const char CHUNK_HEARTBEAT_ACK = 5;
const char CHUNK_SHUTDOWN     = 7;
const char CHUNK_SHUTDOWN_ACK = 8;

const char DATA_FLAG_E = 0x01;
const char DATA_FLAG_B = 0x02;
const char DATA_FLAG_U = 0x04;

struct SctpCommonHdr
{
    ushort src_port;
    ushort dst_port;
    uint vtag;
    uint checksum;
}

struct GapAckBlock
{
    ushort start_off;
    ushort end_off;
}

struct SackChunk
{
    uint cum_tsn_ack;
    uint a_rwnd;
    ushort num_gaps;
    ushort num_dups;
    GapAckBlock[32] gaps;
    uint[16] dups;
}

fn ushort read_be16(char* p) @inline
{
    return ((ushort)p[0] << 8) | (ushort)p[1];
}

fn uint read_be32(char* p) @inline
{
    return ((uint)p[0] << 24) | ((uint)p[1] << 16) | ((uint)p[2] << 8) | (uint)p[3];
}

fn uint read_le32(char* p) @inline
{
    return (uint)p[0] | ((uint)p[1] << 8) | ((uint)p[2] << 16) | ((uint)p[3] << 24);
}

fn void write_be16(char* p, ushort v) @inline
{
    p[0] = (char)(v >> 8);
    p[1] = (char)(v & 0xFF);
}

fn void write_be32(char* p, uint v) @inline
{
    p[0] = (char)((v >> 24) & 0xFF);
    p[1] = (char)((v >> 16) & 0xFF);
    p[2] = (char)((v >> 8) & 0xFF);
    p[3] = (char)(v & 0xFF);
}

fn void write_le32(char* p, uint v) @inline
{
    p[0] = (char)(v & 0xFF);
    p[1] = (char)((v >> 8) & 0xFF);
    p[2] = (char)((v >> 16) & 0xFF);
    p[3] = (char)((v >> 24) & 0xFF);
}

fn uint align4(uint n) @inline
{
    return (n + 3) & ~3u;
}

fn void bulk_copy_bytes(char* dst, char* src, uint n) @noinline
{
    for (uint i = 0; i < n; i++)
    {
        dst[i] = src[i];
    }
}

fn void write_common_hdr(char* pkt, ushort sport, ushort dport, uint vtag)
{
    write_be16(pkt + 0, sport);
    write_be16(pkt + 2, dport);
    write_be32(pkt + 4, vtag);
    write_le32(pkt + 8, 0);
}

fn void finalize_packet_crc(char* pkt, uint pkt_len)
{
    uint crc = crc32c::sctp_crc32c(pkt, pkt_len);
    write_le32(pkt + 8, crc);
}

fn bool verify_packet_hdr(char* pkt, uint pkt_len, SctpCommonHdr* hdr)
{
    if (pkt_len < 12) return false;
    hdr.src_port = read_be16(pkt + 0);
    hdr.dst_port = read_be16(pkt + 2);
    hdr.vtag = read_be32(pkt + 4);
    hdr.checksum = read_le32(pkt + 8);
    uint calc = crc32c::sctp_crc32c(pkt, pkt_len);
    return calc == hdr.checksum;
}

fn uint append_data_chunk(
    char* pkt,
    uint pos,
    char flags,
    uint tsn,
    ushort sid,
    ushort ssn,
    uint ppid,
    char* payload,
    uint payload_len
)
{
    uint chunk_len = 16 + payload_len;
    uint padded = align4(chunk_len);
    pkt[pos + 0] = CHUNK_DATA;
    pkt[pos + 1] = flags;
    write_be16(pkt + pos + 2, (ushort)chunk_len);
    write_be32(pkt + pos + 4, tsn);
    write_be16(pkt + pos + 8, sid);
    write_be16(pkt + pos + 10, ssn);
    write_be32(pkt + pos + 12, ppid);
    bulk_copy_bytes(pkt + pos + 16, payload, payload_len);
    for (uint i = chunk_len; i < padded; i++)
    {
        pkt[pos + i] = 0;
    }
    return pos + padded;
}

fn uint append_sack_chunk(char* pkt, uint pos, SackChunk* sack)
{
    uint chunk_len = 16 + (uint)sack.num_gaps * 4 + (uint)sack.num_dups * 4;
    pkt[pos + 0] = CHUNK_SACK;
    pkt[pos + 1] = 0;
    write_be16(pkt + pos + 2, (ushort)chunk_len);
    write_be32(pkt + pos + 4, sack.cum_tsn_ack);
    write_be32(pkt + pos + 8, sack.a_rwnd);
    write_be16(pkt + pos + 12, sack.num_gaps);
    write_be16(pkt + pos + 14, sack.num_dups);
    uint p = pos + 16;
    for (ushort i = 0; i < sack.num_gaps; i++)
    {
        write_be16(pkt + p, sack.gaps[i].start_off);
        write_be16(pkt + p + 2, sack.gaps[i].end_off);
        p += 4;
    }
    for (ushort i = 0; i < sack.num_dups; i++)
    {
        write_be32(pkt + p, sack.dups[i]);
        p += 4;
    }
    return p;
}

fn bool parse_sack_chunk(char* chunk, uint chunk_len, SackChunk* out)
{
    if (chunk_len < 16) return false;
    out.cum_tsn_ack = read_be32(chunk + 4);
    out.a_rwnd = read_be32(chunk + 8);
    out.num_gaps = read_be16(chunk + 12);
    out.num_dups = read_be16(chunk + 14);
    if (out.num_gaps > 32 || out.num_dups > 16) return false;
    if (chunk_len < 16 + (uint)out.num_gaps * 4 + (uint)out.num_dups * 4) return false;
    uint p = 16;
    for (ushort i = 0; i < out.num_gaps; i++)
    {
        out.gaps[i].start_off = read_be16(chunk + p);
        out.gaps[i].end_off = read_be16(chunk + p + 2);
        p += 4;
    }
    for (ushort i = 0; i < out.num_dups; i++)
    {
        out.dups[i] = read_be32(chunk + p);
        p += 4;
    }
    return true;
}
