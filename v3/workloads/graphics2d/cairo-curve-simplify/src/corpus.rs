use glam::DVec2;

fn splitmix64(state: &mut u64) -> u64 {
    *state = state.wrapping_add(0x9e37_79b9_7f4a_7c15);
    let mut z = *state;
    z = (z ^ (z >> 30)).wrapping_mul(0xbf58_476d_1ce4_e5b9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94d0_49bb_1331_11eb);
    z ^ (z >> 31)
}

fn jitter(state: &mut u64, amp: f64) -> f64 {
    let r = (splitmix64(state) >> 11) as f64 * (1.0 / ((1u64 << 53) as f64));
    (r * 2.0 - 1.0) * amp
}

/// Generates 5 realistic noisy stylus stroke polylines (~1500 total raw samples)
pub fn build_stylus_strokes() -> Vec<Vec<DVec2>> {
    let mut rng = 0x517cc1b727220a95u64;
    let mut strokes = Vec::with_capacity(5);

    // Stroke 0: Calligraphic Archimedean spiral with stylus micro-tremor
    {
        let n = 360;
        let mut pts = Vec::with_capacity(n);
        for i in 0..n {
            let t = i as f64 / (n - 1) as f64;
            let theta = t * 4.5 * std::f64::consts::PI;
            let r = 12.0 + 135.0 * t;
            pts.push(DVec2::new(
                r * theta.cos() + jitter(&mut rng, 0.42),
                r * theta.sin() + jitter(&mut rng, 0.42),
            ));
        }
        strokes.push(pts);
    }

    // Stroke 1: Cursive figure-8 Lissajous signature loop
    {
        let n = 320;
        let mut pts = Vec::with_capacity(n);
        for i in 0..n {
            let t = (i as f64 / (n - 1) as f64) * 2.0 * std::f64::consts::PI;
            let x = 140.0 * t.sin() + 18.0 * (3.0 * t).cos() + jitter(&mut rng, 0.35);
            let y = 78.0 * (2.0 * t).sin() + 12.0 * t.cos() + jitter(&mut rng, 0.35);
            pts.push(DVec2::new(x, y));
        }
        strokes.push(pts);
    }

    // Stroke 2: Piecewise spline with sharp corners (CAD chamfered path + tremor)
    {
        let n = 280;
        let mut pts = Vec::with_capacity(n);
        for i in 0..n {
            let u = i as f64 / (n - 1) as f64;
            let (x, y) = if u < 0.33 {
                let s = u / 0.33;
                (s * 160.0, 40.0 * (s * std::f64::consts::PI).sin())
            } else if u < 0.66 {
                let s = (u - 0.33) / 0.33;
                (160.0 - s * 40.0, s * 130.0)
            } else {
                let s = (u - 0.66) / 0.34;
                (120.0 - s * 120.0, 130.0 - 45.0 * (s * std::f64::consts::PI).sin())
            };
            pts.push(DVec2::new(x + jitter(&mut rng, 0.30), y + jitter(&mut rng, 0.30)));
        }
        strokes.push(pts);
    }

    // Stroke 3: Double-loop flourish (hypotrochoid calligraphy)
    {
        let n = 300;
        let mut pts = Vec::with_capacity(n);
        for i in 0..n {
            let t = (i as f64 / (n - 1) as f64) * 3.0 * std::f64::consts::PI;
            let x = 85.0 * t.cos() + 42.0 * (2.5 * t).cos() + jitter(&mut rng, 0.38);
            let y = 85.0 * t.sin() - 42.0 * (2.5 * t).sin() + jitter(&mut rng, 0.38);
            pts.push(DVec2::new(x, y));
        }
        strokes.push(pts);
    }

    // Stroke 4: Dense wave-modulated S-curve
    {
        let n = 260;
        let mut pts = Vec::with_capacity(n);
        for i in 0..n {
            let t = i as f64 / (n - 1) as f64;
            let x = t * 240.0 + jitter(&mut rng, 0.25);
            let y = 55.0 * (2.0 * std::f64::consts::PI * t).sin()
                + 14.0 * (7.0 * std::f64::consts::PI * t).cos()
                + jitter(&mut rng, 0.28);
            pts.push(DVec2::new(x, y));
        }
        strokes.push(pts);
    }

    strokes
}
