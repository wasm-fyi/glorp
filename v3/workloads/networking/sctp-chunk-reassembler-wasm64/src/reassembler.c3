module reassembler;
import chunks;

const uint NUM_STREAMS = 8;
const uint HEAP_CAP = 64;
const uint TSN_WIN = 512;
const uint TSN_MASK = TSN_WIN - 1;
const uint FRAG_CAP = 256;
const uint MSG_ARENA_SIZE = 32768;

struct TsnSlot
{
    bool valid;
    uint tsn;
    ushort sid;
    ushort ssn;
    uint ppid;
    char flags;
    uint arena_off;
    ushort payload_len;
}

struct StreamHeapNode
{
    ushort ssn;
    uint ppid;
    uint msg_off;
    uint msg_len;
}

struct StreamQueue
{
    ushort next_ssn;
    uint heap_len;
    StreamHeapNode[HEAP_CAP] heap;
    uint delivered_ordered;
    uint delivered_unordered;
}

struct SctpAssoc
{
    uint local_vtag;
    uint peer_vtag;
    uint cum_tsn_ack;
    uint a_rwnd;
    uint[16] dup_tsns;
    ushort dup_count;
    TsnSlot[TSN_WIN] tsn_win;
    StreamQueue[NUM_STREAMS] streams;
    char[MSG_ARENA_SIZE] arena;
    uint arena_pos;
    char[8192] reasm_buf;
    uint reasm_pos;
    uint delivered_msgs;
    uint delivered_bytes;
    uint heartbeat_acks;
    ulong checksum;
}

fn ulong fnv64(ulong h, ulong v) @inline
{
    return (h ^ v) * 1099511628211;
}

// RFC 1982 modular 32-bit serial comparison
fn bool tsn_lt(uint a, uint b) @inline
{
    return (int)(a - b) < 0;
}

fn bool tsn_le(uint a, uint b) @inline
{
    return (int)(a - b) <= 0;
}

// RFC 1982 modular 16-bit serial comparison (uses i32.extend16_s sign-ext!)
fn bool ssn_lt(ushort a, ushort b) @inline
{
    return (int)(short)(a - b) < 0;
}

fn void assoc_init(SctpAssoc* a, uint init_tsn, uint local_vtag, uint peer_vtag)
{
    a.local_vtag = local_vtag;
    a.peer_vtag = peer_vtag;
    a.cum_tsn_ack = init_tsn - 1;
    a.a_rwnd = 65536;
    a.dup_count = 0;
    a.arena_pos = 0;
    a.reasm_pos = 0;
    a.delivered_msgs = 0;
    a.delivered_bytes = 0;
    a.heartbeat_acks = 0;
    a.checksum = 14695981039346656037;

    for (uint i = 0; i < TSN_WIN; i++)
    {
        a.tsn_win[i].valid = false;
    }
    for (uint s = 0; s < NUM_STREAMS; s++)
    {
        a.streams[s].next_ssn = 0;
        a.streams[s].heap_len = 0;
        a.streams[s].delivered_ordered = 0;
        a.streams[s].delivered_unordered = 0;
    }
}

fn void stream_heap_push(StreamQueue* q, StreamHeapNode node)
{
    if (q.heap_len >= HEAP_CAP) return;
    uint idx = q.heap_len++;
    q.heap[idx] = node;
    while (idx > 0)
    {
        uint parent = (idx - 1) >> 1;
        if (ssn_lt(q.heap[idx].ssn, q.heap[parent].ssn))
        {
            StreamHeapNode tmp = q.heap[parent];
            q.heap[parent] = q.heap[idx];
            q.heap[idx] = tmp;
            idx = parent;
        }
        else
        {
            break;
        }
    }
}

fn StreamHeapNode stream_heap_pop(StreamQueue* q)
{
    StreamHeapNode top = q.heap[0];
    q.heap_len--;
    if (q.heap_len > 0)
    {
        q.heap[0] = q.heap[q.heap_len];
        uint idx = 0;
        while (true)
        {
            uint left = idx * 2 + 1;
            uint right = left + 1;
            uint smallest = idx;
            if (left < q.heap_len && ssn_lt(q.heap[left].ssn, q.heap[smallest].ssn))
            {
                smallest = left;
            }
            if (right < q.heap_len && ssn_lt(q.heap[right].ssn, q.heap[smallest].ssn))
            {
                smallest = right;
            }
            if (smallest == idx) break;
            StreamHeapNode tmp = q.heap[idx];
            q.heap[idx] = q.heap[smallest];
            q.heap[smallest] = tmp;
            idx = smallest;
        }
    }
    return top;
}

fn void deliver_msg(SctpAssoc* a, ushort sid, ushort ssn, uint ppid, bool unordered, char* data, uint len)
{
    a.delivered_msgs++;
    a.delivered_bytes += len;
    a.checksum = fnv64(a.checksum, ((ulong)sid << 32) | ((ulong)ssn << 16) | (ulong)(unordered ? 1 : 0));
    a.checksum = fnv64(a.checksum, ((ulong)ppid << 32) | (ulong)len);
    for (uint i = 0; i < len; i++)
    {
        a.checksum = fnv64(a.checksum, (ulong)data[i]);
    }
}

fn void flush_stream_heap(SctpAssoc* a, ushort sid)
{
    StreamQueue* q = &a.streams[sid];
    while (q.heap_len > 0 && q.heap[0].ssn == q.next_ssn)
    {
        StreamHeapNode n = stream_heap_pop(q);
        deliver_msg(a, sid, n.ssn, n.ppid, false, &a.reasm_buf[n.msg_off], n.msg_len);
        q.delivered_ordered++;
        q.next_ssn = (ushort)(q.next_ssn + 1);
    }
}

fn void try_reassemble_at(SctpAssoc* a, uint tsn)
{
    TsnSlot* cur = &a.tsn_win[tsn & TSN_MASK];
    if (!cur.valid || cur.tsn != tsn) return;

    // Fast path: unfragmented message (B=1 && E=1)
    if ((cur.flags & (chunks::DATA_FLAG_B | chunks::DATA_FLAG_E)) == (chunks::DATA_FLAG_B | chunks::DATA_FLAG_E))
    {
        bool unord = (cur.flags & chunks::DATA_FLAG_U) != 0;
        if (cur.sid >= NUM_STREAMS) return;
        if (unord)
        {
            deliver_msg(a, cur.sid, cur.ssn, cur.ppid, true, &a.arena[cur.arena_off], cur.payload_len);
            a.streams[cur.sid].delivered_unordered++;
        }
        else
        {
            if (a.reasm_pos + cur.payload_len > 8192) a.reasm_pos = 0;
            uint off = a.reasm_pos;
            chunks::bulk_copy_bytes(&a.reasm_buf[off], &a.arena[cur.arena_off], cur.payload_len);
            a.reasm_pos += cur.payload_len;
            stream_heap_push(&a.streams[cur.sid], { cur.ssn, cur.ppid, off, cur.payload_len });
            flush_stream_heap(a, cur.sid);
        }
        return;
    }

    // Fragmented message: walk backwards for B=1 and forwards for E=1
    uint start_tsn = tsn;
    uint steps = 0;
    while ((a.tsn_win[start_tsn & TSN_MASK].flags & chunks::DATA_FLAG_B) == 0)
    {
        start_tsn--;
        steps++;
        TsnSlot* prev = &a.tsn_win[start_tsn & TSN_MASK];
        if (!prev.valid || prev.tsn != start_tsn || prev.sid != cur.sid || steps > 16) return;
    }

    uint end_tsn = tsn;
    steps = 0;
    while ((a.tsn_win[end_tsn & TSN_MASK].flags & chunks::DATA_FLAG_E) == 0)
    {
        end_tsn++;
        steps++;
        TsnSlot* nxt = &a.tsn_win[end_tsn & TSN_MASK];
        if (!nxt.valid || nxt.tsn != end_tsn || nxt.sid != cur.sid || steps > 16) return;
    }

    // Only trigger assembly once (when the arriving fragment completes [start_tsn..end_tsn])
    TsnSlot* head = &a.tsn_win[start_tsn & TSN_MASK];
    bool unord = (head.flags & chunks::DATA_FLAG_U) != 0;
    if (head.sid >= NUM_STREAMS) return;

    uint total_len = 0;
    for (uint t = start_tsn; tsn_le(t, end_tsn); t++)
    {
        total_len += a.tsn_win[t & TSN_MASK].payload_len;
    }
    if (a.reasm_pos + total_len > 8192) a.reasm_pos = 0;
    uint msg_off = a.reasm_pos;
    uint wp = msg_off;
    for (uint t = start_tsn; tsn_le(t, end_tsn); t++)
    {
        TsnSlot* f = &a.tsn_win[t & TSN_MASK];
        chunks::bulk_copy_bytes(&a.reasm_buf[wp], &a.arena[f.arena_off], f.payload_len);
        wp += f.payload_len;
    }
    a.reasm_pos += total_len;

    if (unord)
    {
        deliver_msg(a, head.sid, head.ssn, head.ppid, true, &a.reasm_buf[msg_off], total_len);
        a.streams[head.sid].delivered_unordered++;
    }
    else
    {
        stream_heap_push(&a.streams[head.sid], { head.ssn, head.ppid, msg_off, total_len });
        flush_stream_heap(a, head.sid);
    }
}

fn void ingest_data_chunk(SctpAssoc* a, char* chunk, uint chunk_len)
{
    if (chunk_len < 16) return;
    char flags = chunk[1];
    uint tsn = chunks::read_be32(chunk + 4);
    ushort sid = chunks::read_be16(chunk + 8);
    ushort ssn = chunks::read_be16(chunk + 10);
    uint ppid = chunks::read_be32(chunk + 12);
    uint plen = chunk_len - 16;

    // Duplicate check: <= cum_tsn_ack or already present in window
    if (tsn_le(tsn, a.cum_tsn_ack))
    {
        if (a.dup_count < 16) a.dup_tsns[a.dup_count++] = tsn;
        return;
    }
    TsnSlot* slot = &a.tsn_win[tsn & TSN_MASK];
    if (slot.valid && slot.tsn == tsn)
    {
        if (a.dup_count < 16) a.dup_tsns[a.dup_count++] = tsn;
        return;
    }

    if (a.arena_pos + plen > MSG_ARENA_SIZE) a.arena_pos = 0;
    uint off = a.arena_pos;
    chunks::bulk_copy_bytes(&a.arena[off], chunk + 16, plen);
    a.arena_pos += plen;

    slot.valid = true;
    slot.tsn = tsn;
    slot.sid = sid;
    slot.ssn = ssn;
    slot.ppid = ppid;
    slot.flags = flags;
    slot.arena_off = off;
    slot.payload_len = (ushort)plen;

    // Advance cumulative TSN ack while contiguous
    while (true)
    {
        uint next_tsn = a.cum_tsn_ack + 1;
        TsnSlot* ns = &a.tsn_win[next_tsn & TSN_MASK];
        if (ns.valid && ns.tsn == next_tsn)
        {
            a.cum_tsn_ack = next_tsn;
        }
        else
        {
            break;
        }
    }

    try_reassemble_at(a, tsn);
}

fn void build_sack_report(SctpAssoc* a, SackChunk* sack)
{
    sack.cum_tsn_ack = a.cum_tsn_ack;
    sack.a_rwnd = a.a_rwnd;
    sack.num_gaps = 0;
    sack.num_dups = a.dup_count;
    for (ushort i = 0; i < a.dup_count; i++)
    {
        sack.dups[i] = a.dup_tsns[i];
    }
    a.dup_count = 0;

    // Scan TSN window above cum_tsn_ack to build Gap Ack Blocks
    bool in_gap = false;
    ushort start_off = 0;
    for (uint off = 1; off < TSN_WIN - 1; off++)
    {
        uint t = a.cum_tsn_ack + off;
        TsnSlot* s = &a.tsn_win[t & TSN_MASK];
        bool present = s.valid && s.tsn == t;
        if (present && !in_gap)
        {
            in_gap = true;
            start_off = (ushort)off;
        }
        else if (!present && in_gap)
        {
            if (sack.num_gaps < 32)
            {
                sack.gaps[sack.num_gaps++] = { start_off, (ushort)(off - 1) };
            }
            in_gap = false;
        }
    }
    if (in_gap && sack.num_gaps < 32)
    {
        sack.gaps[sack.num_gaps++] = { start_off, (ushort)(TSN_WIN - 2) };
    }
}

fn bool process_packet(SctpAssoc* a, char* pkt, uint pkt_len, char* tx_pkt, uint* tx_len)
{
    SctpCommonHdr hdr;
    if (!chunks::verify_packet_hdr(pkt, pkt_len, &hdr)) return false;
    if (hdr.vtag != a.local_vtag) return false;

    uint pos = 12;
    bool need_sack = false;
    *tx_len = 0;

    while (pos + 4 <= pkt_len)
    {
        char ctype = pkt[pos];
        ushort clen = chunks::read_be16(pkt + pos + 2);
        if (clen < 4 || pos + clen > pkt_len) break;

        if (ctype == chunks::CHUNK_DATA)
        {
            ingest_data_chunk(a, pkt + pos, clen);
            need_sack = true;
        }
        else if (ctype == chunks::CHUNK_HEARTBEAT)
        {
            // Build HEARTBEAT-ACK response packet
            chunks::write_common_hdr(tx_pkt, hdr.dst_port, hdr.src_port, a.peer_vtag);
            tx_pkt[12] = chunks::CHUNK_HEARTBEAT_ACK;
            tx_pkt[13] = 0;
            chunks::write_be16(tx_pkt + 14, clen);
            chunks::bulk_copy_bytes(tx_pkt + 16, pkt + pos + 4, clen - 4);
            uint padded = chunks::align4(clen);
            for (uint k = clen; k < padded; k++) tx_pkt[12 + k] = 0;
            *tx_len = 12 + padded;
            chunks::finalize_packet_crc(tx_pkt, *tx_len);
            a.heartbeat_acks++;
        }
        else if (ctype == chunks::CHUNK_SACK)
        {
            SackChunk sc;
            if (chunks::parse_sack_chunk(pkt + pos, clen, &sc))
            {
                a.checksum = fnv64(a.checksum, ((ulong)sc.cum_tsn_ack << 32) | (ulong)sc.num_gaps);
            }
        }

        pos += chunks::align4(clen);
    }

    if (need_sack && *tx_len == 0)
    {
        SackChunk sack;
        build_sack_report(a, &sack);
        chunks::write_common_hdr(tx_pkt, hdr.dst_port, hdr.src_port, a.peer_vtag);
        *tx_len = chunks::append_sack_chunk(tx_pkt, 12, &sack);
        chunks::finalize_packet_crc(tx_pkt, *tx_len);
    }
    return true;
}
