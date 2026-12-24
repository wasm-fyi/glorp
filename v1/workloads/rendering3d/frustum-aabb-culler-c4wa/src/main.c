extern int benchmark() {
    int *planes = (int *)1024;
    int seed = 83920174;
    int full_vis = 0;
    int part_vis = 0;
    int culled = 0;
    int digest = 5381;

    for (int cam = 0; cam < 6; cam++) {
        int off = cam * 40;
        planes[0] = 256;  planes[1] = 0;    planes[2] = 128;  planes[3] = 20000 + off * 32;
        planes[4] = -256; planes[5] = 0;    planes[6] = 128;  planes[7] = 20000 - off * 32;
        planes[8] = 0;    planes[9] = 256;  planes[10] = 128; planes[11] = 18000;
        planes[12] = 0;   planes[13] = -256; planes[14] = 128; planes[15] = 18000;
        planes[16] = 0;   planes[17] = 0;   planes[18] = 256; planes[19] = -2560;
        planes[20] = 0;   planes[21] = 0;   planes[22] = -256; planes[23] = 128000;

        for (int b = 0; b < 512; b++) {
            seed = seed * 1664525 + 1013904223;
            int cx = ((seed >> 16) & 1023) - 512;
            seed = seed * 1664525 + 1013904223;
            int cy = ((seed >> 16) & 1023) - 512;
            seed = seed * 1664525 + 1013904223;
            int cz = ((seed >> 16) & 1023) - 256;
            int hx = 16 + (b & 31);
            int hy = 16 + ((b >> 2) & 31);
            int hz = 16 + ((b >> 4) & 31);

            int minx = cx - hx; int maxx = cx + hx;
            int miny = cy - hy; int maxy = cy + hy;
            int minz = cz - hz; int maxz = cz + hz;

            int state = 2;
            for (int p = 0; p < 6; p++) {
                int nx = planes[p * 4 + 0];
                int ny = planes[p * 4 + 1];
                int nz = planes[p * 4 + 2];
                int d = planes[p * 4 + 3];

                int px = nx >= 0 ? maxx : minx;
                int py = ny >= 0 ? maxy : miny;
                int pz = nz >= 0 ? maxz : minz;
                if (nx * px + ny * py + nz * pz + d < 0) {
                    state = 0;
                    break;
                }

                int qx = nx >= 0 ? minx : maxx;
                int qy = ny >= 0 ? miny : maxy;
                int qz = nz >= 0 ? minz : maxz;
                if (nx * qx + ny * qy + nz * qz + d < 0) {
                    state = 1;
                }
            }

            if (state == 0) culled++;
            else if (state == 1) part_vis++;
            else full_vis++;

            digest = ((digest << 5) + digest) ^ (state * 19 + b);
        }
    }

    return digest ^ (full_vis * 73 + part_vis * 37 + culled * 17);
}
