module crc32c;

uint[256] g_crc32c_tab;
bool g_crc_inited = false;

fn void crc32c_init()
{
    if (g_crc_inited) return;
    const uint POLY = 0x82F63B78; // Reflected Castagnoli 0x1EDC6F41
    for (uint i = 0; i < 256; i++)
    {
        uint c = i;
        for (uint b = 0; b < 8; b++)
        {
            c = (c & 1) != 0 ? (POLY ^ (c >> 1)) : (c >> 1);
        }
        g_crc32c_tab[i] = c;
    }
    g_crc_inited = true;
}

fn uint sctp_crc32c(char* pkt, uint len)
{
    crc32c_init();
    uint crc = 0xFFFFFFFF;
    for (uint i = 0; i < len; i++)
    {
        // Bytes 8..11 are the checksum field, treated as 0x00 during computation
        uint byte_val = (i >= 8 && i < 12) ? 0 : (uint)pkt[i];
        crc = g_crc32c_tab[(crc ^ byte_val) & 0xFF] ^ (crc >> 8);
    }
    return ~crc;
}
