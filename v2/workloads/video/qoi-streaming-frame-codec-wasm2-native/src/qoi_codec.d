module qoi_codec;

extern(C) @nogc nothrow:

void* memcpy(void* dst, const(void)* src, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    const(ubyte)* s = cast(const(ubyte)*)src;
    for (size_t i = 0; i < n; i++) d[i] = s[i];
    return dst;
}

void* memset(void* dst, int c, size_t n) {
    ubyte* d = cast(ubyte*)dst;
    ubyte v = cast(ubyte)c;
    for (size_t i = 0; i < n; i++) d[i] = v;
    return dst;
}

enum ubyte QOI_OP_INDEX = 0x00;
enum ubyte QOI_OP_DIFF  = 0x40;
enum ubyte QOI_OP_LUMA  = 0x80;
enum ubyte QOI_OP_RUN   = 0xC0;
enum ubyte QOI_OP_RGB   = 0xFE;
enum ubyte QOI_OP_RGBA  = 0xFF;
enum ubyte QOI_MASK_2   = 0xC0;

struct QoiRgba {
    ubyte r, g, b, a;
}

struct QoiTagStats {
    uint run_cnt;
    uint index_cnt;
    uint diff_cnt;
    uint luma_cnt;
    uint rgb_cnt;
    uint rgba_cnt;
}

private uint qoi_hash(QoiRgba px) @trusted {
    return (cast(uint)px.r * 3u + cast(uint)px.g * 5u +
            cast(uint)px.b * 7u + cast(uint)px.a * 11u) & 63u;
}

private bool qoi_eq(QoiRgba a, QoiRgba b) @trusted {
    return a.r == b.r && a.g == b.g && a.b == b.b && a.a == b.a;
}

private void write_be32(ubyte* p, uint v) {
    p[0] = cast(ubyte)(v >> 24);
    p[1] = cast(ubyte)(v >> 16);
    p[2] = cast(ubyte)(v >> 8);
    p[3] = cast(ubyte)(v & 0xFFu);
}

private uint read_be32(const(ubyte)* p) {
    return (cast(uint)p[0] << 24) | (cast(uint)p[1] << 16) |
           (cast(uint)p[2] << 8) | cast(uint)p[3];
}

size_t qoi_encode_rgba(
    const(ubyte)* pixels, uint width, uint height, ubyte channels, ubyte colorspace,
    ubyte* out_buf, size_t out_cap, QoiTagStats* stats
) {
    if (width == 0 || height == 0 || (channels != 3 && channels != 4)) return 0;
    size_t npix = cast(size_t)width * cast(size_t)height;
    if (out_cap < 14 + 8) return 0;

    out_buf[0] = 'q'; out_buf[1] = 'o'; out_buf[2] = 'i'; out_buf[3] = 'f';
    write_be32(out_buf + 4, width);
    write_be32(out_buf + 8, height);
    out_buf[12] = channels;
    out_buf[13] = colorspace;

    QoiRgba[64] index;
    memset(&index[0], 0, index.sizeof);
    QoiRgba prev = QoiRgba(0, 0, 0, 255);
    uint run = 0;
    size_t p = 14;

    if (stats !is null) {
        memset(stats, 0, QoiTagStats.sizeof);
    }

    for (size_t i = 0; i < npix; i++) {
        size_t off = i * channels;
        QoiRgba px;
        px.r = pixels[off + 0];
        px.g = pixels[off + 1];
        px.b = pixels[off + 2];
        px.a = (channels == 4) ? pixels[off + 3] : 255;

        if (qoi_eq(px, prev)) {
            run++;
            if (run == 62 || i + 1 == npix) {
                if (p + 1 > out_cap) return 0;
                out_buf[p++] = cast(ubyte)(QOI_OP_RUN | (run - 1));
                if (stats !is null) stats.run_cnt++;
                run = 0;
            }
        } else {
            if (run > 0) {
                if (p + 1 > out_cap) return 0;
                out_buf[p++] = cast(ubyte)(QOI_OP_RUN | (run - 1));
                if (stats !is null) stats.run_cnt++;
                run = 0;
            }

            uint idx_pos = qoi_hash(px);
            if (qoi_eq(index[idx_pos], px)) {
                if (p + 1 > out_cap) return 0;
                out_buf[p++] = cast(ubyte)(QOI_OP_INDEX | idx_pos);
                if (stats !is null) stats.index_cnt++;
            } else {
                index[idx_pos] = px;

                if (px.a == prev.a) {
                    int vr = cast(int)cast(byte)(px.r - prev.r);
                    int vg = cast(int)cast(byte)(px.g - prev.g);
                    int vb = cast(int)cast(byte)(px.b - prev.b);
                    int vg_r = vr - vg;
                    int vg_b = vb - vg;

                    if (vr > -3 && vr < 2 && vg > -3 && vg < 2 && vb > -3 && vb < 2) {
                        if (p + 1 > out_cap) return 0;
                        out_buf[p++] = cast(ubyte)(QOI_OP_DIFF | ((vr + 2) << 4) | ((vg + 2) << 2) | (vb + 2));
                        if (stats !is null) stats.diff_cnt++;
                    } else if (vg_r > -9 && vg_r < 8 && vg > -33 && vg < 32 && vg_b > -9 && vg_b < 8) {
                        if (p + 2 > out_cap) return 0;
                        out_buf[p++] = cast(ubyte)(QOI_OP_LUMA | (vg + 32));
                        out_buf[p++] = cast(ubyte)(((vg_r + 8) << 4) | (vg_b + 8));
                        if (stats !is null) stats.luma_cnt++;
                    } else {
                        if (p + 4 > out_cap) return 0;
                        out_buf[p++] = QOI_OP_RGB;
                        out_buf[p++] = px.r;
                        out_buf[p++] = px.g;
                        out_buf[p++] = px.b;
                        if (stats !is null) stats.rgb_cnt++;
                    }
                } else {
                    if (p + 5 > out_cap) return 0;
                    out_buf[p++] = QOI_OP_RGBA;
                    out_buf[p++] = px.r;
                    out_buf[p++] = px.g;
                    out_buf[p++] = px.b;
                    out_buf[p++] = px.a;
                    if (stats !is null) stats.rgba_cnt++;
                }
            }
        }
        prev = px;
    }

    if (p + 8 > out_cap) return 0;
    for (int k = 0; k < 7; k++) out_buf[p++] = 0x00;
    out_buf[p++] = 0x01;
    return p;
}

enum DecodeState : ubyte {
    HEADER,
    TAG,
    OP_LUMA_2,
    OP_RGB_BYTES,
    OP_RGBA_BYTES,
    DONE
}

struct QoiStreamDecoder {
    DecodeState state;
    ubyte[14] hdr_buf;
    uint hdr_pos;
    uint width;
    uint height;
    ubyte channels;
    ubyte colorspace;

    QoiRgba[64] index;
    QoiRgba prev;
    uint total_pixels;
    uint pix_written;

    ubyte[4] tmp;
    uint tmp_need;
    uint tmp_pos;
    int luma_dg;

    ubyte* out_pixels;
    size_t out_cap;
    bool err;
}

void qoi_stream_init(QoiStreamDecoder* d, ubyte* out_pixels, size_t out_cap) {
    d.state = DecodeState.HEADER;
    d.hdr_pos = 0;
    d.width = 0;
    d.height = 0;
    d.channels = 0;
    d.colorspace = 0;
    memset(&d.index[0], 0, d.index.sizeof);
    d.prev = QoiRgba(0, 0, 0, 255);
    d.total_pixels = 0;
    d.pix_written = 0;
    d.tmp_need = 0;
    d.tmp_pos = 0;
    d.luma_dg = 0;
    d.out_pixels = out_pixels;
    d.out_cap = out_cap;
    d.err = false;
}

private void emit_pixel(QoiStreamDecoder* d, QoiRgba px) {
    if (d.pix_written >= d.total_pixels) return;
    size_t off = cast(size_t)d.pix_written * d.channels;
    if (off + d.channels > d.out_cap) {
        d.err = true;
        return;
    }
    d.out_pixels[off + 0] = px.r;
    d.out_pixels[off + 1] = px.g;
    d.out_pixels[off + 2] = px.b;
    if (d.channels == 4) {
        d.out_pixels[off + 3] = px.a;
    }
    d.pix_written++;
    if (d.pix_written == d.total_pixels) {
        d.state = DecodeState.DONE;
    }
}

bool qoi_stream_feed(QoiStreamDecoder* d, const(ubyte)* data, size_t len) {
    size_t i = 0;
    while (i < len && !d.err && d.state != DecodeState.DONE) {
        final switch (d.state) {
            case DecodeState.HEADER:
                d.hdr_buf[d.hdr_pos++] = data[i++];
                if (d.hdr_pos == 14) {
                    if (d.hdr_buf[0] != 'q' || d.hdr_buf[1] != 'o' ||
                        d.hdr_buf[2] != 'i' || d.hdr_buf[3] != 'f') {
                        d.err = true;
                        return false;
                    }
                    d.width = read_be32(&d.hdr_buf[4]);
                    d.height = read_be32(&d.hdr_buf[8]);
                    d.channels = d.hdr_buf[12];
                    d.colorspace = d.hdr_buf[13];
                    if (d.width == 0 || d.height == 0 || (d.channels != 3 && d.channels != 4)) {
                        d.err = true;
                        return false;
                    }
                    d.total_pixels = d.width * d.height;
                    d.state = DecodeState.TAG;
                }
                break;

            case DecodeState.TAG:
                ubyte b1 = data[i++];
                if (b1 == QOI_OP_RGB) {
                    d.tmp_need = 3;
                    d.tmp_pos = 0;
                    d.state = DecodeState.OP_RGB_BYTES;
                } else if (b1 == QOI_OP_RGBA) {
                    d.tmp_need = 4;
                    d.tmp_pos = 0;
                    d.state = DecodeState.OP_RGBA_BYTES;
                } else {
                    ubyte tag = b1 & QOI_MASK_2;
                    if (tag == QOI_OP_INDEX) {
                        QoiRgba px = d.index[b1 & 63];
                        d.prev = px;
                        emit_pixel(d, px);
                    } else if (tag == QOI_OP_DIFF) {
                        QoiRgba px = d.prev;
                        px.r = cast(ubyte)(px.r + (((b1 >> 4) & 3) - 2));
                        px.g = cast(ubyte)(px.g + (((b1 >> 2) & 3) - 2));
                        px.b = cast(ubyte)(px.b + ((b1 & 3) - 2));
                        d.index[qoi_hash(px)] = px;
                        d.prev = px;
                        emit_pixel(d, px);
                    } else if (tag == QOI_OP_LUMA) {
                        d.luma_dg = cast(int)(b1 & 0x3F) - 32;
                        d.state = DecodeState.OP_LUMA_2;
                    } else { // QOI_OP_RUN
                        uint run = (b1 & 0x3F) + 1;
                        for (uint r = 0; r < run && d.pix_written < d.total_pixels; r++) {
                            emit_pixel(d, d.prev);
                        }
                    }
                }
                break;

            case DecodeState.OP_LUMA_2:
                ubyte b2 = data[i++];
                int vg = d.luma_dg;
                int vr = vg + (cast(int)((b2 >> 4) & 0x0F) - 8);
                int vb = vg + (cast(int)(b2 & 0x0F) - 8);
                QoiRgba px = d.prev;
                px.r = cast(ubyte)(px.r + vr);
                px.g = cast(ubyte)(px.g + vg);
                px.b = cast(ubyte)(px.b + vb);
                d.index[qoi_hash(px)] = px;
                d.prev = px;
                d.state = DecodeState.TAG;
                emit_pixel(d, px);
                break;

            case DecodeState.OP_RGB_BYTES:
                d.tmp[d.tmp_pos++] = data[i++];
                if (d.tmp_pos == 3) {
                    QoiRgba px = QoiRgba(d.tmp[0], d.tmp[1], d.tmp[2], d.prev.a);
                    d.index[qoi_hash(px)] = px;
                    d.prev = px;
                    d.state = DecodeState.TAG;
                    emit_pixel(d, px);
                }
                break;

            case DecodeState.OP_RGBA_BYTES:
                d.tmp[d.tmp_pos++] = data[i++];
                if (d.tmp_pos == 4) {
                    QoiRgba px = QoiRgba(d.tmp[0], d.tmp[1], d.tmp[2], d.tmp[3]);
                    d.index[qoi_hash(px)] = px;
                    d.prev = px;
                    d.state = DecodeState.TAG;
                    emit_pixel(d, px);
                }
                break;

            case DecodeState.DONE:
                break;
        }
    }
    return !d.err;
}
