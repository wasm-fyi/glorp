module main;
import chunks;
import reassembler;

struct PlannedData
{
    uint tsn;
    ushort sid;
    ushort ssn;
    uint ppid;
    char flags;
    ushort len;
    char seed;
}

SctpAssoc g_assoc;
char[2048] g_rx_pkt;
char[1024] g_tx_pkt;
char[256] g_payload;
PlannedData[256] g_plan;
uint[256] g_order;

fn void fill_payload(uint tsn, char seed, uint len)
{
    for (uint i = 0; i < len; i++)
    {
        g_payload[i] = (char)((tsn * 31 + i * 17 + (uint)seed) & 0xFF);
    }
}

fn ulong benchmark() @export("benchmark")
{
    const uint INIT_TSN = 100000;
    const uint LOCAL_VTAG = 0x51C7A001;
    const uint PEER_VTAG  = 0x99887766;

    reassembler::assoc_init(&g_assoc, INIT_TSN, LOCAL_VTAG, PEER_VTAG);

    // Plan 160 DATA chunks across 8 streams (mix of unfragmented, 2/3-part fragmented, ordered & unordered)
    uint n_chunks = 0;
    ushort[reassembler::NUM_STREAMS] next_ssn;
    for (uint s = 0; s < reassembler::NUM_STREAMS; s++) next_ssn[s] = 0;

    uint tsn = INIT_TSN;
    for (uint msg = 0; msg < 96; msg++)
    {
        ushort sid = (ushort)(msg & 7);
        bool unord = (msg % 5) == 0;
        char uflag = unord ? chunks::DATA_FLAG_U : 0;
        ushort ssn = unord ? (ushort)(msg * 3) : next_ssn[sid]++;
        uint ppid = 60 + sid;

        if ((msg % 4) == 1)
        {
            // 3-fragment message
            g_plan[n_chunks++] = { tsn++, sid, ssn, ppid, uflag | chunks::DATA_FLAG_B, 40, (char)msg };
            g_plan[n_chunks++] = { tsn++, sid, ssn, ppid, uflag, 44, (char)(msg + 1) };
            g_plan[n_chunks++] = { tsn++, sid, ssn, ppid, uflag | chunks::DATA_FLAG_E, 36, (char)(msg + 2) };
        }
        else if ((msg % 4) == 2)
        {
            // 2-fragment message
            g_plan[n_chunks++] = { tsn++, sid, ssn, ppid, uflag | chunks::DATA_FLAG_B, 48, (char)msg };
            g_plan[n_chunks++] = { tsn++, sid, ssn, ppid, uflag | chunks::DATA_FLAG_E, 52, (char)(msg + 3) };
        }
        else
        {
            // Unfragmented message
            g_plan[n_chunks++] = { tsn++, sid, ssn, ppid, uflag | chunks::DATA_FLAG_B | chunks::DATA_FLAG_E, 64 + (ushort)(msg & 31), (char)msg };
        }
    }

    // Build out-of-order delivery permutation with intentional gaps (every 7th chunk delayed)
    uint n_ord = 0;
    for (uint i = 0; i < n_chunks; i++)
    {
        if ((i % 7) != 3) g_order[n_ord++] = i;
    }
    // Inject 4 duplicate TSNs in the middle
    for (uint d = 0; d < 4; d++)
    {
        g_order[n_ord++] = d * 10;
    }
    // Deliver delayed gap-closing chunks at the end
    for (uint i = 0; i < n_chunks; i++)
    {
        if ((i % 7) == 3) g_order[n_ord++] = i;
    }

    ulong h = 14695981039346656037;
    uint idx = 0;
    uint batch = 0;
    while (idx < n_ord)
    {
        // Bundle 2-3 DATA chunks per SCTP packet
        chunks::write_common_hdr(&g_rx_pkt[0], 5001, 5002, LOCAL_VTAG);
        uint pos = 12;
        uint take = (n_ord - idx >= 3) ? 3 : (n_ord - idx);
        for (uint k = 0; k < take; k++)
        {
            PlannedData* pd = &g_plan[g_order[idx++]];
            fill_payload(pd.tsn, pd.seed, pd.len);
            pos = chunks::append_data_chunk(
                &g_rx_pkt[0],
                pos,
                pd.flags,
                pd.tsn,
                pd.sid,
                pd.ssn,
                pd.ppid,
                &g_payload[0],
                pd.len
            );
        }
        chunks::finalize_packet_crc(&g_rx_pkt[0], pos);

        uint tx_len = 0;
        if (!reassembler::process_packet(&g_assoc, &g_rx_pkt[0], pos, &g_tx_pkt[0], &tx_len))
        {
            return 0xDEAD0001;
        }
        if (tx_len > 0)
        {
            // Verify emitted SACK packet CRC and parse Gap Ack Blocks
            SctpCommonHdr tx_hdr;
            if (!chunks::verify_packet_hdr(&g_tx_pkt[0], tx_len, &tx_hdr)) return 0xDEAD0002;
            SackChunk sc;
            if (!chunks::parse_sack_chunk(&g_tx_pkt[12], tx_len - 12, &sc)) return 0xDEAD0003;
            h = reassembler::fnv64(h, ((ulong)sc.cum_tsn_ack << 32) | ((ulong)sc.num_gaps << 16) | (ulong)sc.num_dups);
        }

        // Send a HEARTBEAT packet every 8 batches
        if ((batch & 7) == 4)
        {
            chunks::write_common_hdr(&g_rx_pkt[0], 5001, 5002, LOCAL_VTAG);
            g_rx_pkt[12] = chunks::CHUNK_HEARTBEAT;
            g_rx_pkt[13] = 0;
            chunks::write_be16(&g_rx_pkt[14], 16);
            chunks::write_be16(&g_rx_pkt[16], 1); // Heartbeat Info TLV
            chunks::write_be16(&g_rx_pkt[18], 12);
            chunks::write_be32(&g_rx_pkt[20], batch);
            chunks::write_be32(&g_rx_pkt[24], 0xCAFEBABE);
            chunks::finalize_packet_crc(&g_rx_pkt[0], 28);

            uint hb_tx_len = 0;
            if (!reassembler::process_packet(&g_assoc, &g_rx_pkt[0], 28, &g_tx_pkt[0], &hb_tx_len))
            {
                return 0xDEAD0004;
            }
            if (hb_tx_len != 28 || g_tx_pkt[12] != chunks::CHUNK_HEARTBEAT_ACK) return 0xDEAD0005;
            h = reassembler::fnv64(h, (ulong)hb_tx_len ^ batch);
        }
        batch++;
    }

    // Verify all 96 messages delivered and cumulative TSN caught up completely
    if (g_assoc.delivered_msgs != 96 || g_assoc.cum_tsn_ack != tsn - 1)
    {
        return 0xDEAD0006;
    }

    h = reassembler::fnv64(h, g_assoc.checksum);
    h = reassembler::fnv64(h, ((ulong)g_assoc.delivered_msgs << 32) | (ulong)g_assoc.delivered_bytes);
    h = reassembler::fnv64(h, ((ulong)g_assoc.cum_tsn_ack << 32) | (ulong)g_assoc.heartbeat_acks);
    return h;
}
