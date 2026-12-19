module g711;

const int MULAW_BIAS = 0x84;
const int MULAW_CLIP = 32635;

// ITU-T G.711 segment lookup for 8-bit MSB scan
const char[256] EXP_LUT = {
    0,0,1,1,2,2,2,2,3,3,3,3,3,3,3,3,
    4,4,4,4,4,4,4,4,4,4,4,4,4,4,4,4,
    5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,
    5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,5,
    6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,
    6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,
    6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,
    6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,6,
    7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,
    7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,
    7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,
    7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,
    7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,
    7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,
    7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,
    7,7,7,7,7,7,7,7,7,7,7,7,7,7,7,7
};

short[256] mulaw_decode_lut;
short[256] alaw_decode_lut;
char[256] mulaw_to_alaw_lut;
char[256] alaw_to_mulaw_lut;

fn char linear_to_mulaw(short pcm) {
    int sign = 0;
    int sample = (int)pcm;
    if (sample < 0) {
        sample = -sample;
        sign = 0x80;
    }
    if (sample > MULAW_CLIP) sample = MULAW_CLIP;
    sample += MULAW_BIAS;

    int exponent = (int)EXP_LUT[(sample >> 7) & 0xFF];
    int mantissa = (sample >> (exponent + 3)) & 0x0F;
    char ulaw = (char)((sign | (exponent << 4) | mantissa) ^ 0xFF);
    return ulaw;
}

fn short mulaw_decode_compute(char ulaw_in) {
    int ulaw = (int)(ulaw_in ^ 0xFF);
    int sign = ulaw & 0x80;
    int exponent = (ulaw >> 4) & 0x07;
    int mantissa = ulaw & 0x0F;
    int sample = (((mantissa << 3) + MULAW_BIAS) << exponent) - MULAW_BIAS;
    return (short)(sign != 0 ? -sample : sample);
}

fn char linear_to_alaw(short pcm) {
    int mask = 0xD5;
    int sample = (int)pcm;
    if (sample < 0) {
        sample = -sample - 1;
        if (sample < 0) sample = 0;
        mask = 0x55;
    }
    if (sample > 32767) sample = 32767;

    int seg = 7;
    int val = sample >> 8;
    if (val == 0) {
        seg = 0;
        int mant = (sample >> 4) & 0x0F;
        return (char)((mant) ^ mask);
    }
    seg = 1;
    int tmp = sample >> 5;
    while (seg < 7 && tmp >= 16) {
        tmp >>= 1;
        seg++;
    }
    int mant = (sample >> (seg + 3)) & 0x0F;
    return (char)(((seg << 4) | mant) ^ mask);
}

fn short alaw_decode_compute(char alaw_in) {
    int a = (int)(alaw_in ^ 0x55);
    int t = (a & 0x0F) << 4;
    int seg = (a & 0x70) >> 4;
    if (seg == 0) {
        t += 8;
    } else if (seg == 1) {
        t += 0x108;
    } else {
        t += 0x108;
        t <<= (seg - 1);
    }
    return (short)((a & 0x80) != 0 ? t : -t);
}

fn void init_tables() {
    for (int i = 0; i < 256; i++) {
        char code = (char)i;
        mulaw_decode_lut[i] = mulaw_decode_compute(code);
        alaw_decode_lut[i] = alaw_decode_compute(code);
    }
    for (int i = 0; i < 256; i++) {
        mulaw_to_alaw_lut[i] = linear_to_alaw(mulaw_decode_lut[i]);
        alaw_to_mulaw_lut[i] = linear_to_mulaw(alaw_decode_lut[i]);
    }
}

fn short mulaw_to_linear(char u) @inline {
    return mulaw_decode_lut[(int)u & 0xFF];
}

fn short alaw_to_linear(char a) @inline {
    return alaw_decode_lut[(int)a & 0xFF];
}
