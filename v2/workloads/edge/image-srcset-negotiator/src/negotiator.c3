module negotiator;

const int FMT_JPEG = 0;
const int FMT_PNG  = 1;
const int FMT_WEBP = 2;
const int FMT_AVIF = 3;
const int FMT_JXL  = 4;
const int NUM_FMTS = 5;

struct AcceptPrefs
{
    float[5] q; // indexed by FMT_*
}

struct SrcsetCandidate
{
    int width;      // >0 if 'w' descriptor, else 0
    float dpr;      // >0 if 'x' descriptor, else 0.0
    int native_fmt; // intrinsic format of candidate
    int index;
}

struct ClientHints
{
    int viewport_w; // Viewport-Width (0 if absent)
    int hint_w;     // Sec-CH-Width / Width (0 if absent)
    float dpr;      // Sec-CH-DPR / DPR (default 1.0)
    bool save_data; // Save-Data: on
    int ect;        // 0=4g, 1=3g, 2=2g, 3=slow-2g
}

struct NegotiatedResult
{
    int chosen_idx;
    int chosen_fmt;
    int target_width;
    int quality;
    int dpr_x100;
    int est_bytes;
    int score_q12;
}

fn int to_lower(int c) @inline
{
    if (c >= 'A' && c <= 'Z') return c + 32;
    return c;
}

fn bool eq_ci(char* a, int alen, char* b, int blen)
{
    if (alen != blen) return false;
    for (int i = 0; i < alen; i++)
    {
        if (to_lower((int)a[i]) != to_lower((int)b[i])) return false;
    }
    return true;
}

fn float parse_qval(char* s, int len)
{
    int pos = 0;
    while (pos < len && (s[pos] == ' ' || s[pos] == '\t')) pos++;
    if (pos >= len) return 1.0f;
    float whole = 0.0f;
    float frac = 0.0f;
    float div = 1.0f;
    bool seen_dot = false;
    while (pos < len)
    {
        char ch = s[pos++];
        if (ch == '.')
        {
            if (seen_dot) break;
            seen_dot = true;
            continue;
        }
        if (ch < '0' || ch > '9') break;
        if (!seen_dot)
        {
            whole = whole * 10.0f + (float)(ch - '0');
        }
        else
        {
            div *= 10.0f;
            frac += (float)(ch - '0') / div;
        }
    }
    float v = whole + frac;
    if (v < 0.0f) v = 0.0f;
    if (v > 1.0f) v = 1.0f;
    return v;
}

fn AcceptPrefs parse_accept(char* hdr)
{
    AcceptPrefs prefs;
    for (int i = 0; i < NUM_FMTS; i++) prefs.q[i] = 0.0f;
    float wildcard_img = 0.0f;
    float wildcard_any = 0.0f;

    int i = 0;
    while (hdr[i] != 0)
    {
        while (hdr[i] == ' ' || hdr[i] == '\t' || hdr[i] == ',') i++;
        if (hdr[i] == 0) break;
        int start = i;
        while (hdr[i] != 0 && hdr[i] != ',') i++;
        int end = i;

        // Find ';' separating media-type from parameters
        int semi = start;
        while (semi < end && hdr[semi] != ';') semi++;
        int mt_end = semi;
        while (mt_end > start && (hdr[mt_end - 1] == ' ' || hdr[mt_end - 1] == '\t')) mt_end--;
        int mt_len = mt_end - start;

        float q = 1.0f;
        int p = semi + 1;
        while (p < end)
        {
            while (p < end && (hdr[p] == ' ' || hdr[p] == '\t' || hdr[p] == ';')) p++;
            if (p + 1 < end && (hdr[p] == 'q' || hdr[p] == 'Q') && hdr[p + 1] == '=')
            {
                q = parse_qval(hdr + p + 2, end - (p + 2));
                break;
            }
            while (p < end && hdr[p] != ';') p++;
        }

        char* mt = hdr + start;
        if (eq_ci(mt, mt_len, "image/avif", 10)) { prefs.q[FMT_AVIF] = q; }
        else if (eq_ci(mt, mt_len, "image/webp", 10)) { prefs.q[FMT_WEBP] = q; }
        else if (eq_ci(mt, mt_len, "image/jpeg", 10)) { prefs.q[FMT_JPEG] = q; }
        else if (eq_ci(mt, mt_len, "image/png", 9))   { prefs.q[FMT_PNG]  = q; }
        else if (eq_ci(mt, mt_len, "image/jxl", 9))   { prefs.q[FMT_JXL]  = q; }
        else if (eq_ci(mt, mt_len, "image/*", 7))     { wildcard_img = q; }
        else if (eq_ci(mt, mt_len, "*/*", 3))         { wildcard_any = q; }
    }

    for (int f = 0; f < NUM_FMTS; f++)
    {
        if (prefs.q[f] == 0.0f)
        {
            if (wildcard_img > 0.0f) { prefs.q[f] = wildcard_img * 0.9f; }
            else if (wildcard_any > 0.0f) { prefs.q[f] = wildcard_any * 0.7f; }
        }
    }
    if (prefs.q[FMT_JPEG] == 0.0f) prefs.q[FMT_JPEG] = 0.5f;
    return prefs;
}

fn int parse_srcset(char* srcset, SrcsetCandidate* out, int max_out)
{
    int count = 0;
    int i = 0;
    while (srcset[i] != 0 && count < max_out)
    {
        while (srcset[i] == ' ' || srcset[i] == '\t' || srcset[i] == ',') i++;
        if (srcset[i] == 0) break;

        // URL token
        int url_s = i;
        while (srcset[i] != 0 && srcset[i] != ' ' && srcset[i] != '\t' && srcset[i] != ',') i++;
        int url_e = i;

        int fmt = FMT_JPEG;
        if (url_e - url_s >= 4)
        {
            char* tail = srcset + url_e - 4;
            if (eq_ci(tail, 4, ".png", 4)) { fmt = FMT_PNG; }
            else if (eq_ci(tail, 4, "webp", 4)) { fmt = FMT_WEBP; }
            else if (eq_ci(tail, 4, "avif", 4)) { fmt = FMT_AVIF; }
            else if (eq_ci(tail, 4, ".jxl", 4)) { fmt = FMT_JXL; }
        }

        while (srcset[i] == ' ' || srcset[i] == '\t') i++;
        int w_val = 0;
        float x_val = 0.0f;
        if (srcset[i] != 0 && srcset[i] != ',')
        {
            int d_s = i;
            while (srcset[i] != 0 && srcset[i] != ' ' && srcset[i] != '\t' && srcset[i] != ',') i++;
            int d_e = i;
            if (d_e > d_s)
            {
                char unit = srcset[d_e - 1];
                if (unit == 'w' || unit == 'W')
                {
                    int v = 0;
                    for (int k = d_s; k < d_e - 1; k++)
                    {
                        if (srcset[k] >= '0' && srcset[k] <= '9') v = v * 10 + (int)(srcset[k] - '0');
                    }
                    w_val = v;
                }
                else if (unit == 'x' || unit == 'X')
                {
                    x_val = parse_qval(srcset + d_s, d_e - 1 - d_s);
                    // parse_qval clamps to 1.0, so handle >1x manually
                    float whole = 0.0f;
                    float frac = 0.0f;
                    float div = 1.0f;
                    bool dot = false;
                    for (int k = d_s; k < d_e - 1; k++)
                    {
                        char ch = srcset[k];
                        if (ch == '.') { dot = true; continue; }
                        if (ch >= '0' && ch <= '9')
                        {
                            if (!dot) { whole = whole * 10.0f + (float)(ch - '0'); }
                            else { div *= 10.0f; frac += (float)(ch - '0') / div; }
                        }
                    }
                    x_val = whole + frac;
                }
            }
        }
        while (srcset[i] != 0 && srcset[i] != ',') i++;

        if (w_val == 0 && x_val == 0.0f) x_val = 1.0f;
        out[count].width = w_val;
        out[count].dpr = x_val;
        out[count].native_fmt = fmt;
        out[count].index = count;
        count++;
    }
    return count;
}

fn int eval_sizes(char* sizes, int viewport_w)
{
    if (viewport_w <= 0) viewport_w = 1024;
    int i = 0;
    while (sizes[i] != 0)
    {
        while (sizes[i] == ' ' || sizes[i] == '\t' || sizes[i] == ',') i++;
        if (sizes[i] == 0) break;
        int start = i;
        while (sizes[i] != 0 && sizes[i] != ',') i++;
        int end = i;

        bool matched = true;
        int val_s = start;
        if (sizes[start] == '(')
        {
            int close = start + 1;
            while (close < end && sizes[close] != ')') close++;
            // Check max-width or min-width inside parens
            bool is_max = false;
            bool is_min = false;
            int bp = 0;
            for (int k = start + 1; k + 9 < close; k++)
            {
                if (eq_ci(sizes + k, 9, "max-width", 9)) is_max = true;
                if (eq_ci(sizes + k, 9, "min-width", 9)) is_min = true;
            }
            for (int k = start + 1; k < close; k++)
            {
                if (sizes[k] >= '0' && sizes[k] <= '9')
                {
                    bp = bp * 10 + (int)(sizes[k] - '0');
                }
            }
            if (is_max) { matched = (viewport_w <= bp); }
            else if (is_min) { matched = (viewport_w >= bp); }
            val_s = close + 1;
        }
        if (matched)
        {
            while (val_s < end && (sizes[val_s] == ' ' || sizes[val_s] == '\t')) val_s++;
            int num = 0;
            int k = val_s;
            while (k < end && sizes[k] >= '0' && sizes[k] <= '9')
            {
                num = num * 10 + (int)(sizes[k] - '0');
                k++;
            }
            if (k + 1 < end && sizes[k] == 'v' && sizes[k + 1] == 'w')
            {
                return (viewport_w * num) / 100;
            }
            if (num > 0) return num;
        }
    }
    return viewport_w;
}

fn int sat_f32_to_i32(float x) @noinline
{
    return (int)x;
}

fn NegotiatedResult negotiate(char* accept_hdr, char* srcset, char* sizes, ClientHints* hints) @noinline
{
    AcceptPrefs prefs = parse_accept(accept_hdr);
    SrcsetCandidate[12] cands;
    int nc = parse_srcset(srcset, &cands[0], 12);

    int slot_w = hints.hint_w > 0 ? hints.hint_w : eval_sizes(sizes, hints.viewport_w);
    float eff_dpr = hints.dpr;
    if (hints.save_data && eff_dpr > 1.5f) eff_dpr = 1.5f;
    if (hints.ect >= 2 && eff_dpr > 1.25f) eff_dpr = 1.25f;

    float desired_px_f = (float)slot_w * eff_dpr;
    if (hints.save_data) desired_px_f *= 0.85f;
    int desired_px = sat_f32_to_i32(desired_px_f + 0.5f);
    if (desired_px < 64) desired_px = 64;

    // Compression efficiency factor & base quality per format
    float[5] bpp_factor;
    bpp_factor[FMT_JPEG] = 0.24f;
    bpp_factor[FMT_PNG]  = 0.55f;
    bpp_factor[FMT_WEBP] = 0.165f;
    bpp_factor[FMT_AVIF] = 0.115f;
    bpp_factor[FMT_JXL]  = 0.130f;

    int base_q = 82;
    if (hints.save_data) base_q -= 14;
    base_q -= hints.ect * 6;
    if (base_q < 45) base_q = 45;

    NegotiatedResult best;
    best.chosen_idx = 0;
    best.chosen_fmt = FMT_JPEG;
    best.target_width = desired_px;
    best.quality = base_q;
    best.dpr_x100 = sat_f32_to_i32(eff_dpr * 100.0f + 0.5f);
    best.est_bytes = 0;
    best.score_q12 = -100000000;

    float bw_weight = hints.save_data ? 1.85f : (1.0f + (float)hints.ect * 0.45f);

    for (int ci = 0; ci < nc; ci++)
    {
        int cand_w = cands[ci].width > 0
            ? cands[ci].width
            : sat_f32_to_i32((float)slot_w * cands[ci].dpr + 0.5f);
        if (cand_w <= 0) cand_w = slot_w;

        // Sharpness / scaling distortion score
        float ratio = (float)cand_w / (float)desired_px;
        float sharp_score;
        if (ratio >= 1.0f)
        {
            // Slight over-delivery is sharp, huge over-delivery wastes decode memory
            float over = ratio - 1.0f;
            sharp_score = 100.0f - over * 18.0f;
        }
        else
        {
            // Upscaling penalty is steep
            float under = 1.0f - ratio;
            sharp_score = 100.0f - under * under * 160.0f;
        }

        for (int fmt = 0; fmt < NUM_FMTS; fmt++)
        {
            float q_accept = prefs.q[fmt];
            if (q_accept <= 0.0f) continue;

            // Quality tweak per format
            int fmt_q = base_q;
            if (fmt == FMT_AVIF) { fmt_q -= 12; }
            else if (fmt == FMT_WEBP) { fmt_q -= 4; }
            else if (fmt == FMT_PNG) { fmt_q = 95; }
            if (fmt_q < 38) fmt_q = 38;

            // Estimated payload bytes assuming 16:10 aspect ratio
            float pixels = (float)cand_w * ((float)cand_w * 0.625f);
            float q_scale = (float)fmt_q / 80.0f;
            float est_kb = (pixels * bpp_factor[fmt] * q_scale) / 1024.0f;

            float transcode_bonus = (fmt == cands[ci].native_fmt) ? 6.0f : 0.0f;
            float score = sharp_score
                + q_accept * 32.0f
                + transcode_bonus
                - est_kb * 0.22f * bw_weight;

            int score_q = sat_f32_to_i32(score * 4096.0f);
            if (score_q > best.score_q12)
            {
                best.chosen_idx = cands[ci].index;
                best.chosen_fmt = fmt;
                best.target_width = cand_w;
                best.quality = fmt_q;
                best.est_bytes = sat_f32_to_i32(est_kb * 1024.0f);
                best.score_q12 = score_q;
            }
        }
    }

    return best;
}
