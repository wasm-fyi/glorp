module filters;

import surface;

@nogc nothrow:

enum EdgeMode : ubyte {
    None = 0,
    Duplicate = 1,
}

enum BlendMode : ubyte {
    Normal = 0,
    Multiply = 1,
    Screen = 2,
    Darken = 3,
    Lighten = 4,
}

enum CompositeOp : ubyte {
    Over = 0,
    In = 1,
    Out = 2,
    Atop = 3,
    Xor = 4,
    Arithmetic = 5,
}

struct ColorMatrix5x4 {
    // Rows 0..3 represent output R, G, B, A; columns 0..3 = R, G, B, A; col 4 = offset
    float[20] m = 0.0f;
}

ColorMatrix5x4 makeIdentityMatrix() {
    ColorMatrix5x4 cm;
    foreach (i; 0 .. 20) cm.m[i] = 0.0f;
    cm.m[0] = 1.0f;
    cm.m[6] = 1.0f;
    cm.m[12] = 1.0f;
    cm.m[18] = 1.0f;
    return cm;
}

ColorMatrix5x4 makeSaturateMatrix(float s) {
    ColorMatrix5x4 cm;
    foreach (i; 0 .. 20) cm.m[i] = 0.0f;
    float inv = 1.0f - s;
    float r = 0.213f * inv;
    float g = 0.715f * inv;
    float b = 0.072f * inv;
    cm.m[0] = r + s; cm.m[1] = g;     cm.m[2] = b;
    cm.m[5] = r;     cm.m[6] = g + s; cm.m[7] = b;
    cm.m[10] = r;    cm.m[11] = g;    cm.m[12] = b + s;
    cm.m[18] = 1.0f;
    return cm;
}

ColorMatrix5x4 makeHueRotateMatrix(float deg) {
    float rad = deg * (3.14159265358979323846f / 180.0f);
    float c = cosf_approx(rad);
    float s = sinf_approx(rad);
    ColorMatrix5x4 cm;
    foreach (i; 0 .. 20) cm.m[i] = 0.0f;
    cm.m[0]  = 0.213f + c * 0.787f - s * 0.213f;
    cm.m[1]  = 0.715f - c * 0.715f - s * 0.715f;
    cm.m[2]  = 0.072f - c * 0.072f + s * 0.928f;

    cm.m[5]  = 0.213f - c * 0.213f + s * 0.143f;
    cm.m[6]  = 0.715f + c * 0.285f + s * 0.140f;
    cm.m[7]  = 0.072f - c * 0.072f - s * 0.283f;

    cm.m[10] = 0.213f - c * 0.213f - s * 0.787f;
    cm.m[11] = 0.715f - c * 0.715f + s * 0.715f;
    cm.m[12] = 0.072f + c * 0.928f + s * 0.072f;

    cm.m[18] = 1.0f;
    return cm;
}

ColorMatrix5x4 makeSepiaMatrix(float amount) {
    float t = 1.0f - amount;
    ColorMatrix5x4 cm;
    foreach (i; 0 .. 20) cm.m[i] = 0.0f;
    cm.m[0] = 0.393f + 0.607f * t; cm.m[1] = 0.769f * amount;      cm.m[2] = 0.189f * amount;
    cm.m[5] = 0.349f * amount;     cm.m[6] = 0.686f + 0.314f * t;  cm.m[7] = 0.168f * amount;
    cm.m[10] = 0.272f * amount;    cm.m[11] = 0.534f * amount;     cm.m[12] = 0.131f + 0.869f * t;
    cm.m[18] = 1.0f;
    return cm;
}

void extractSourceAlpha(const Surface* src, Surface* dst) {
    for (int i = 0; i < PIXELS; i++) {
        float a = src.data[i][3];
        dst.data[i] = make4(0.0f, 0.0f, 0.0f, a);
    }
}

void feFlood(Surface* dst, f32x4 premulColor) {
    clearSurface(dst, premulColor);
}

void feOffset(const Surface* src, Surface* dst, int dx, int dy) {
    for (int y = 0; y < HEIGHT; y++) {
        int sy = y - dy;
        if (sy < 0 || sy >= HEIGHT) {
            for (int x = 0; x < WIDTH; x++) {
                dst.data[y * WIDTH + x] = splat4(0.0f);
            }
            continue;
        }
        for (int x = 0; x < WIDTH; x++) {
            int sx = x - dx;
            if (sx < 0 || sx >= WIDTH) {
                dst.data[y * WIDTH + x] = splat4(0.0f);
            } else {
                dst.data[y * WIDTH + x] = src.data[sy * WIDTH + sx];
            }
        }
    }
}

// 5x4 SVG feColorMatrix operating on unpremultiplied linear RGBA in SIMD128 f32x4
void feColorMatrix(const Surface* src, Surface* dst, const ColorMatrix5x4* cm) {
    f32x4 col0 = make4(cm.m[0], cm.m[5], cm.m[10], cm.m[15]);
    f32x4 col1 = make4(cm.m[1], cm.m[6], cm.m[11], cm.m[16]);
    f32x4 col2 = make4(cm.m[2], cm.m[7], cm.m[12], cm.m[17]);
    f32x4 col3 = make4(cm.m[3], cm.m[8], cm.m[13], cm.m[18]);
    f32x4 bias = make4(cm.m[4], cm.m[9], cm.m[14], cm.m[19]);

    for (int i = 0; i < PIXELS; i++) {
        f32x4 p = src.data[i];
        float a = p[3];
        f32x4 up;
        if (a > 1e-6f) {
            float invA = 1.0f / a;
            up = make4(p[0] * invA, p[1] * invA, p[2] * invA, a);
        } else {
            up = splat4(0.0f);
        }

        f32x4 res = col0 * splat4(up[0])
                  + col1 * splat4(up[1])
                  + col2 * splat4(up[2])
                  + col3 * splat4(up[3])
                  + bias;
        res = clamp01(res);
        float outA = res[3];
        dst.data[i] = make4(res[0] * outA, res[1] * outA, res[2] * outA, outA);
    }
}

// SVG spec box size d = floor(s * 3 * sqrt(2*pi) / 4 + 0.5)
private int computeBoxSize(float sigma) {
    if (sigma <= 0.0f) return 1;
    // 3 * sqrt(2*pi) / 4 = 1.8799712
    int d = cast(int)(sigma * 1.8799712f + 0.5f);
    if (d < 1) d = 1;
    return d;
}

private void boxBlurH(const Surface* src, Surface* dst, int boxW, int leftPad, int rightPad, EdgeMode edge) {
    float invW = 1.0f / cast(float)boxW;
    f32x4 invVec = splat4(invW);
    for (int y = 0; y < HEIGHT; y++) {
        int row = y * WIDTH;
        f32x4 acc = splat4(0.0f);
        // Initialize window for x = 0: [-leftPad .. rightPad]
        for (int k = -leftPad; k <= rightPad; k++) {
            if (k < 0) {
                if (edge == EdgeMode.Duplicate) acc += src.data[row];
            } else if (k >= WIDTH) {
                if (edge == EdgeMode.Duplicate) acc += src.data[row + WIDTH - 1];
            } else {
                acc += src.data[row + k];
            }
        }
        dst.data[row] = acc * invVec;

        for (int x = 1; x < WIDTH; x++) {
            int remX = x - 1 - leftPad;
            int addX = x + rightPad;
            f32x4 remVal = splat4(0.0f);
            f32x4 addVal = splat4(0.0f);
            if (remX >= 0 && remX < WIDTH) {
                remVal = src.data[row + remX];
            } else if (edge == EdgeMode.Duplicate) {
                remVal = src.data[row + (remX < 0 ? 0 : WIDTH - 1)];
            }
            if (addX >= 0 && addX < WIDTH) {
                addVal = src.data[row + addX];
            } else if (edge == EdgeMode.Duplicate) {
                addVal = src.data[row + (addX < 0 ? 0 : WIDTH - 1)];
            }
            acc = acc + addVal - remVal;
            dst.data[row + x] = acc * invVec;
        }
    }
}

private void boxBlurV(const Surface* src, Surface* dst, int boxH, int topPad, int botPad, EdgeMode edge) {
    float invH = 1.0f / cast(float)boxH;
    f32x4 invVec = splat4(invH);
    for (int x = 0; x < WIDTH; x++) {
        f32x4 acc = splat4(0.0f);
        for (int k = -topPad; k <= botPad; k++) {
            if (k < 0) {
                if (edge == EdgeMode.Duplicate) acc += src.data[x];
            } else if (k >= HEIGHT) {
                if (edge == EdgeMode.Duplicate) acc += src.data[(HEIGHT - 1) * WIDTH + x];
            } else {
                acc += src.data[k * WIDTH + x];
            }
        }
        dst.data[x] = acc * invVec;

        for (int y = 1; y < HEIGHT; y++) {
            int remY = y - 1 - topPad;
            int addY = y + botPad;
            f32x4 remVal = splat4(0.0f);
            f32x4 addVal = splat4(0.0f);
            if (remY >= 0 && remY < HEIGHT) {
                remVal = src.data[remY * WIDTH + x];
            } else if (edge == EdgeMode.Duplicate) {
                remVal = src.data[(remY < 0 ? 0 : HEIGHT - 1) * WIDTH + x];
            }
            if (addY >= 0 && addY < HEIGHT) {
                addVal = src.data[addY * WIDTH + x];
            } else if (edge == EdgeMode.Duplicate) {
                addVal = src.data[(addY < 0 ? 0 : HEIGHT - 1) * WIDTH + x];
            }
            acc = acc + addVal - remVal;
            dst.data[y * WIDTH + x] = acc * invVec;
        }
    }
}

// SVG 1.1 three-pass box-blur approximation to Gaussian blur in f32x4 SIMD128
void feGaussianBlur(const Surface* src, Surface* dst, Surface* scratch, float stdDevX, float stdDevY, EdgeMode edge) {
    int dx = computeBoxSize(stdDevX);
    int dy = computeBoxSize(stdDevY);

    // Copy src -> dst as starting buffer if no horizontal blur
    if (dx <= 1) {
        for (int i = 0; i < PIXELS; i++) dst.data[i] = src.data[i];
    } else if ((dx & 1) == 1) {
        int half = dx / 2;
        boxBlurH(src, scratch, dx, half, half, edge);
        boxBlurH(scratch, dst, dx, half, half, edge);
        boxBlurH(dst, scratch, dx, half, half, edge);
        for (int i = 0; i < PIXELS; i++) dst.data[i] = scratch.data[i];
    } else {
        int half = dx / 2;
        // SVG spec alternating even-width offsets: (d/2, d/2-1), (d/2-1, d/2), (d/2, d/2) with d+1
        boxBlurH(src, scratch, dx, half, half - 1, edge);
        boxBlurH(scratch, dst, dx, half - 1, half, edge);
        boxBlurH(dst, scratch, dx + 1, half, half, edge);
        for (int i = 0; i < PIXELS; i++) dst.data[i] = scratch.data[i];
    }

    if (dy <= 1) {
        return;
    } else if ((dy & 1) == 1) {
        int half = dy / 2;
        boxBlurV(dst, scratch, dy, half, half, edge);
        boxBlurV(scratch, dst, dy, half, half, edge);
        boxBlurV(dst, scratch, dy, half, half, edge);
        for (int i = 0; i < PIXELS; i++) dst.data[i] = scratch.data[i];
    } else {
        int half = dy / 2;
        boxBlurV(dst, scratch, dy, half, half - 1, edge);
        boxBlurV(scratch, dst, dy, half - 1, half, edge);
        boxBlurV(dst, scratch, dy + 1, half, half, edge);
        for (int i = 0; i < PIXELS; i++) dst.data[i] = scratch.data[i];
    }
}

// SVG feBlend (in = srcA, in2 = srcB) in premultiplied linear f32x4
void feBlend(const Surface* inA, const Surface* inB, Surface* dst, BlendMode mode) {
    f32x4 ones = splat4(1.0f);
    for (int i = 0; i < PIXELS; i++) {
        f32x4 a = inA.data[i];
        f32x4 b = inB.data[i];
        float aa = a[3];
        float ab = b[3];
        f32x4 invAa = splat4(1.0f - aa);
        f32x4 invAb = splat4(1.0f - ab);

        f32x4 res;
        final switch (mode) {
            case BlendMode.Normal:
                res = a + b * invAa;
                break;
            case BlendMode.Multiply:
                res = a * b + a * invAb + b * invAa;
                res[3] = aa + ab - aa * ab;
                break;
            case BlendMode.Screen:
                res = a + b - a * b;
                break;
            case BlendMode.Darken:
                res = min4(a * splat4(ab), b * splat4(aa)) + a * invAb + b * invAa;
                res[3] = aa + ab - aa * ab;
                break;
            case BlendMode.Lighten:
                res = max4(a * splat4(ab), b * splat4(aa)) + a * invAb + b * invAa;
                res[3] = aa + ab - aa * ab;
                break;
        }
        dst.data[i] = clamp01(res);
        cast(void)ones;
    }
}

// SVG feComposite in premultiplied f32x4
void feComposite(
    const Surface* inA,
    const Surface* inB,
    Surface* dst,
    CompositeOp op,
    float k1 = 0.0f,
    float k2 = 0.0f,
    float k3 = 0.0f,
    float k4 = 0.0f
) {
    f32x4 vk1 = splat4(k1);
    f32x4 vk2 = splat4(k2);
    f32x4 vk3 = splat4(k3);
    f32x4 vk4 = splat4(k4);

    for (int i = 0; i < PIXELS; i++) {
        f32x4 a = inA.data[i];
        f32x4 b = inB.data[i];
        float aa = a[3];
        float ab = b[3];
        f32x4 res;
        final switch (op) {
            case CompositeOp.Over:
                res = a + b * splat4(1.0f - aa);
                break;
            case CompositeOp.In:
                res = a * splat4(ab);
                break;
            case CompositeOp.Out:
                res = a * splat4(1.0f - ab);
                break;
            case CompositeOp.Atop:
                res = a * splat4(ab) + b * splat4(1.0f - aa);
                break;
            case CompositeOp.Xor:
                res = a * splat4(1.0f - ab) + b * splat4(1.0f - aa);
                break;
            case CompositeOp.Arithmetic:
                res = vk1 * (a * b) + vk2 * a + vk3 * b + vk4;
                break;
        }
        dst.data[i] = clamp01(res);
    }
}

// SVG feMerge: SrcOver stack of N inputs
void feMerge(const Surface*[] inputs, Surface* dst) {
    clearSurface(dst, splat4(0.0f));
    for (size_t k = 0; k < inputs.length; k++) {
        const Surface* s = inputs[k];
        for (int i = 0; i < PIXELS; i++) {
            f32x4 src = s.data[i];
            f32x4 cur = dst.data[i];
            dst.data[i] = src + cur * splat4(1.0f - src[3]);
        }
    }
}

// SVG feDropShadow composite primitive: blur(alpha(in)) -> offset(dx, dy) -> colorize -> merge(shadow, in)
void feDropShadow(
    const Surface* src,
    Surface* dst,
    Surface* tmpAlpha,
    Surface* tmpBlur,
    Surface* tmpOffset,
    Surface* scratch,
    float stdDevX,
    float stdDevY,
    int dx,
    int dy,
    f32x4 floodColor
) {
    extractSourceAlpha(src, tmpAlpha);
    feGaussianBlur(tmpAlpha, tmpBlur, scratch, stdDevX, stdDevY, EdgeMode.None);
    feOffset(tmpBlur, tmpOffset, dx, dy);
    // Colorize shadow: premultiply floodColor by shadow alpha
    for (int i = 0; i < PIXELS; i++) {
        float sa = tmpOffset.data[i][3];
        tmpAlpha.data[i] = floodColor * splat4(sa);
    }
    const Surface*[2] layers = [tmpAlpha, src];
    feMerge(layers, dst);
}
