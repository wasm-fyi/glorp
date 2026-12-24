def build_sine_lut(lut: list[int]) -> int:
    # Parabolic quarter-wave approximation scaled to [-4096, 4096]
    i: int = 0
    while i < 64:
        q: int = i & 15
        quad: int = (i >> 4) & 3
        if quad == 1 or quad == 3:
            q = 16 - q
        val: int = (q * (32 - q) * 16) & 0x7FFFFFFF
        if quad >= 2:
            val = -val
        lut[i] = val
        i = i + 1
    return 64


def benchmark() -> int:
    lut: list[int] = [0] * 64
    build_sine_lut(lut)
    # 4 inharmonic bell partials: carrier/modulator phase increments & envelopes
    c_phase: list[int] = [0] * 4
    m_phase: list[int] = [0] * 4
    c_inc: list[int] = [211, 422, 589, 863]
    m_inc: list[int] = [295, 591, 827, 1207]
    env: list[int] = [0] * 4
    decay: list[int] = [254, 252, 249, 246]
    checksum: int = 0
    strike: int = 0
    while strike < 16:
        p: int = 0
        while p < 4:
            c_phase[p] = (strike * 37 * (p + 1)) & 0xFFFF
            m_phase[p] = (strike * 53 * (p + 1)) & 0xFFFF
            env[p] = 4096 - p * 512
            p = p + 1
        sample: int = 0
        while sample < 384:
            mix: int = 0
            p = 0
            while p < 4:
                m_idx: int = (m_phase[p] >> 10) & 63
                mod_val: int = (lut[m_idx] * env[p]) >> 12
                c_idx: int = ((c_phase[p] + (mod_val << 2)) >> 10) & 63
                out: int = (lut[c_idx] * env[p]) >> 12
                mix = mix + out
                c_phase[p] = (c_phase[p] + c_inc[p]) & 0xFFFF
                m_phase[p] = (m_phase[p] + m_inc[p]) & 0xFFFF
                if (sample & 7) == 7:
                    env[p] = (env[p] * decay[p]) >> 8
                p = p + 1
            checksum = (checksum * 17 + (mix + 32768)) % 16777213
            sample = sample + 1
        strike = strike + 1
    return checksum & 0x7FFFFFFF
