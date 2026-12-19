module morton;

// Spread lower 16 bits of x into even bit positions: x0 -> bit 0, x1 -> bit 2, ...
fn uint part1by1(uint x) {
    x &= 0x0000ffff;
    x = (x ^ (x << 8)) & 0x00ff00ff;
    x = (x ^ (x << 4)) & 0x0f0f0f0f;
    x = (x ^ (x << 2)) & 0x33333333;
    x = (x ^ (x << 1)) & 0x55555555;
    return x;
}

// Compact even bits back into lower 16 bits
fn uint compact1by1(uint x) {
    x &= 0x55555555;
    x = (x ^ (x >> 1)) & 0x33333333;
    x = (x ^ (x >> 2)) & 0x0f0f0f0f;
    x = (x ^ (x >> 4)) & 0x00ff00ff;
    x = (x ^ (x >> 8)) & 0x0000ffff;
    return x;
}

// Bit-interleaved Morton Z-order index: row bits at odd positions, col bits at even positions.
// Quadrant order for 2x2 sub-blocks: 00=TL, 01=TR, 10=BL, 11=BR.
fn uint morton_encode(uint row, uint col) @inline {
    return (part1by1(row) << 1) | part1by1(col);
}

fn void morton_decode(uint z, uint* row_out, uint* col_out) @inline {
    *col_out = compact1by1(z);
    *row_out = compact1by1(z >> 1);
}

// Convert row-major (rows x cols) into padded power-of-2 (dim x dim) Z-Morton array
fn void pack_to_morton(double* row_major, uint rows, uint cols, double* z_dst, uint dim) {
    uint total = dim * dim;
    for (uint i = 0; i < total; i++) {
        z_dst[i] = 0.0;
    }
    for (uint r = 0; r < rows; r++) {
        uint r_bits = part1by1(r) << 1;
        uint row_off = r * cols;
        for (uint c = 0; c < cols; c++) {
            z_dst[r_bits | part1by1(c)] = row_major[row_off + c];
        }
    }
}

// Extract (rows x cols) row-major matrix from Z-Morton array
fn void unpack_from_morton(double* z_src, double* row_major, uint rows, uint cols) {
    for (uint r = 0; r < rows; r++) {
        uint r_bits = part1by1(r) << 1;
        uint row_off = r * cols;
        for (uint c = 0; c < cols; c++) {
            row_major[row_off + c] = z_src[r_bits | part1by1(c)];
        }
    }
}

// Multiply a Z-Morton matrix A (dim x dim) by vector x -> y without unpacking
fn void morton_matvec(double* z_a, uint dim, double* x, double* y) {
    for (uint i = 0; i < dim; i++) y[i] = 0.0;
    uint total = dim * dim;
    for (uint z = 0; z < total; z++) {
        uint r = compact1by1(z >> 1);
        uint c = compact1by1(z);
        y[r] += z_a[z] * x[c];
    }
}
