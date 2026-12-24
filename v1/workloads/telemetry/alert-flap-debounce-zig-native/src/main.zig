// Alert flap debouncer with consecutive-breach hysteresis and cool-down suppression.

const CHANNELS = 64;
const TICKS = 256;

const ChanState = struct {
    firing: u8,
    breach_streak: u8,
    ok_streak: u8,
    cooldown: u8,
    transitions: u16,
};

export fn benchmark() u32 {
    var init_state: [CHANNELS]ChanState = undefined;
    var state: [CHANNELS]ChanState = undefined;

    for (0..CHANNELS) |c| {
        init_state[c] = .{
            .firing = 0,
            .breach_streak = 0,
            .ok_streak = 0,
            .cooldown = 0,
            .transitions = 0,
        };
    }
    @memcpy(state[0..CHANNELS], init_state[0..CHANNELS]);

    var seed: u32 = 0xA1E4_7F1A;
    var suppressed: u32 = 0;
    var fired_ticks: u32 = 0;

    for (0..TICKS) |t| {
        for (0..CHANNELS) |c| {
            seed = seed *% 1664525 +% 1013904223;
            const wave: i32 = @intCast(((t + c * 5) & 31));
            const metric: i32 = wave *% 4 +% @as(i32, @intCast((seed >> 20) & 31));
            const high_thresh: i32 = 95;
            const low_thresh: i32 = 65;

            var st = &state[c];
            if (st.cooldown > 0) st.cooldown -= 1;

            if (st.firing == 0) {
                if (metric >= high_thresh) {
                    st.breach_streak +%= 1;
                    if (st.breach_streak >= 3) {
                        if (st.cooldown == 0) {
                            st.firing = 1;
                            st.transitions +%= 1;
                            st.ok_streak = 0;
                        } else {
                            suppressed +%= 1;
                        }
                    }
                } else {
                    st.breach_streak = 0;
                }
            } else {
                fired_ticks +%= 1;
                if (metric <= low_thresh) {
                    st.ok_streak +%= 1;
                    if (st.ok_streak >= 2) {
                        st.firing = 0;
                        st.breach_streak = 0;
                        st.cooldown = 6;
                        st.transitions +%= 1;
                    }
                } else {
                    st.ok_streak = 0;
                }
            }
        }
    }

    var hash: u32 = (fired_ticks << 12) ^ suppressed;
    for (0..CHANNELS) |c| {
        hash = (hash *% 31) ^ @as(u32, state[c].transitions) ^ (@as(u32, state[c].firing) << 16);
    }
    return hash;
}
