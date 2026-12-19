module main;
import negotiator;

fn ulong fnv1a_u64(ulong h, ulong v) @inline
{
    h ^= v;
    return h * 1099511628211;
}

fn ulong benchmark() @export("benchmark")
{
    ulong h = 14695981039346656037;

    char*[6] accepts = {
        "image/avif,image/webp,image/png,image/svg+xml,image/*;q=0.8,*/*;q=0.5",
        "image/webp,image/apng,image/*;q=0.8,*/*;q=0.5",
        "image/jpeg,image/png,*/*;q=0.5",
        "image/jxl;q=1.0,image/avif;q=0.9,image/webp;q=0.8,image/jpeg;q=0.7",
        "image/avif;q=0.7,image/webp;q=0.95,image/jpeg;q=0.6",
        "text/html,application/xhtml+xml,image/webp,*/*;q=0.8"
    };

    char*[4] srcsets = {
        "/img/hero-320.jpg 320w, /img/hero-640.jpg 640w, /img/hero-960.webp 960w, /img/hero-1280.avif 1280w, /img/hero-1920.jpg 1920w",
        "/cdn/avatar-1x.png 1x, /cdn/avatar-15x.webp 1.5x, /cdn/avatar-2x.avif 2x, /cdn/avatar-3x.png 3x",
        "/p/card-240.webp 240w, /p/card-480.webp 480w, /p/card-720.webp 720w, /p/card-1080.webp 1080w",
        "/banner-400.jpg 400w, /banner-800.jpg 800w, /banner-1600.jxl 1600w, /banner-2400.avif 2400w"
    };

    char*[4] sizes_list = {
        "(max-width: 480px) 100vw, (max-width: 1024px) 50vw, 720px",
        "128px",
        "(max-width: 600px) 92vw, (max-width: 1200px) 33vw, 400px",
        "(min-width: 1440px) 1400px, 100vw"
    };

    ClientHints[8] hint_profiles = {
        { 390,  0,   3.0f,  false, 0 }, // Modern flagship mobile on 4G
        { 390,  0,   3.0f,  true,  2 }, // Mobile Save-Data on 2G
        { 768,  384, 2.0f,  false, 1 }, // Tablet with Sec-CH-Width on 3G
        { 1440, 0,   2.0f,  false, 0 }, // HiDPI laptop
        { 1920, 0,   1.0f,  false, 0 }, // 1080p desktop
        { 2560, 0,   1.5f,  false, 0 }, // QHD workstation
        { 360,  0,   2.0f,  true,  3 }, // Low-end phone slow-2g + Save-Data
        { 1280, 640, 1.25f, false, 1 }  // Scaled Windows laptop on 3G
    };

    // Evaluate full matrix: 6 accepts x 4 srcsets x 8 client hint profiles = 192 negotiations
    for (int ai = 0; ai < 6; ai++)
    {
        for (int si = 0; si < 4; si++)
        {
            for (int hi = 0; hi < 8; hi++)
            {
                NegotiatedResult res = negotiator::negotiate(
                    accepts[ai],
                    srcsets[si],
                    sizes_list[si],
                    &hint_profiles[hi]
                );
                h = fnv1a_u64(h, (ulong)(uint)res.chosen_idx);
                h = fnv1a_u64(h, (ulong)(uint)res.chosen_fmt);
                h = fnv1a_u64(h, (ulong)(uint)res.target_width);
                h = fnv1a_u64(h, (ulong)(uint)res.quality);
                h = fnv1a_u64(h, (ulong)(uint)res.dpr_x100);
                h = fnv1a_u64(h, (ulong)(uint)res.est_bytes);
                h = fnv1a_u64(h, (ulong)(uint)res.score_q12);
            }
        }
    }

    return h;
}
