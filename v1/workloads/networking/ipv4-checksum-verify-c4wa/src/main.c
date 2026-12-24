int ipv4_cksum(char *pkt, int len) {
    int sum = 0;
    for (int i = 0; i < len; i += 2) {
        int hi = (int)pkt[i] & 255;
        int lo = (int)pkt[i + 1] & 255;
        sum += (hi << 8) | lo;
    }
    for (; (sum >> 16) != 0; ) {
        sum = (sum & 65535) + ((sum >> 16) & 65535);
    }
    return (~sum) & 65535;
}

extern int benchmark() {
    char *pkt = (char *)1024;
    int seed = 13572468;
    int valid = 0;
    int invalid = 0;
    int digest = 216613626;

    for (int p = 0; p < 512; p++) {
        int ihl_words = 5 + (p & 3);
        int hdr_len = ihl_words * 4;
        pkt[0] = (char)(64 + ihl_words);
        pkt[1] = 0;
        for (int i = 2; i < hdr_len; i++) {
            seed = seed * 1664525 + 1013904223;
            pkt[i] = (char)((seed >> 16) & 255);
        }
        pkt[10] = 0;
        pkt[11] = 0;

        int cksum = ipv4_cksum(pkt, hdr_len);
        pkt[10] = (char)((cksum >> 8) & 255);
        pkt[11] = (char)(cksum & 255);

        if ((p % 7) == 0) {
            pkt[hdr_len - 1] = (char)(((int)pkt[hdr_len - 1] ^ 1) & 255);
        }

        int verify = ipv4_cksum(pkt, hdr_len);
        if (verify == 0) valid++;
        else invalid++;

        digest = (digest ^ (cksum + verify * 3)) * 16777619;
    }

    return digest ^ (valid * 1021 + invalid * 37);
}
