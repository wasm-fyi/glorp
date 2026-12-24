def benchmark() -> int:
    # 32-glyph synthetic font (0 = space, 1..31 = letters/punctuation)
    # 16x16 kerning class adjustment table
    adv: list[int] = [0] * 32
    ascent: list[int] = [0] * 32
    descent: list[int] = [0] * 32
    kern: list[int] = [0] * 256

    g: int = 0
    while g < 32:
        adv[g] = 480 if g == 0 else (520 + ((g * 73) % 420))
        ascent[g] = 680 + ((g * 29) & 127)
        descent[g] = 160 + ((g * 17) & 63)
        g = g + 1

    i: int = 0
    while i < 256:
        # Signed kerning pair adjustment in font units (-90..+40)
        k_val: int = ((i * 37 + 11) % 130) - 90
        kern[i] = k_val if (i & 3) == 0 else 0
        i = i + 1

    max_line_w: int = 12000
    line_x: int = 0
    line_count: int = 1
    line_max_asc: int = 0
    line_max_desc: int = 0
    baseline_y: int = 0
    prev_g: int = -1
    checksum: int = 0

    rng: int = 667789
    pos: int = 0
    while pos < 1600:
        rng = (rng * 1597 + 51749) & 1048575
        glyph: int = 0 if ((rng >> 14) & 7) == 0 else (1 + ((rng >> 6) % 31))

        k_adj: int = 0
        if prev_g > 0 and glyph > 0:
            k_adj = kern[((prev_g & 15) << 4) | (glyph & 15)]

        step_w: int = adv[glyph] + k_adj
        if line_x + step_w > max_line_w and line_x > 0:
            baseline_y = baseline_y + line_max_asc + line_max_desc + 180
            checksum = (checksum * 31 + line_x + (baseline_y & 65535)) % 16777213
            line_count = line_count + 1
            line_x = 0
            line_max_asc = 0
            line_max_desc = 0
            prev_g = -1
            step_w = adv[glyph]

        line_x = line_x + step_w
        if ascent[glyph] > line_max_asc:
            line_max_asc = ascent[glyph]
        if descent[glyph] > line_max_desc:
            line_max_desc = descent[glyph]
        checksum = (checksum + ((line_x + k_adj + 256) & 1023)) % 16777213
        prev_g = glyph
        pos = pos + 1

    baseline_y = baseline_y + line_max_asc + line_max_desc
    return (checksum + line_count * 1009 + (baseline_y % 16777213)) % 16777213
