use crate::allpass::Allpass;
use crate::comb::Comb;

const FIXED_GAIN: f32 = 0.015;
const SCALE_WET: f32 = 3.0;
const SCALE_DRY: f32 = 2.0;
const SCALE_DAMP: f32 = 0.4;
const SCALE_ROOM: f32 = 0.28;
const OFFSET_ROOM: f32 = 0.7;
const STEREO_SPREAD: usize = 23;

// Jezar Freeverb 44.1 kHz comb & allpass tuning lengths (left + stereo spread for right)
const COMB_1: usize = 1116;
const COMB_2: usize = 1188;
const COMB_3: usize = 1277;
const COMB_4: usize = 1356;
const COMB_5: usize = 1422;
const COMB_6: usize = 1491;
const COMB_7: usize = 1557;
const COMB_8: usize = 1617;

const AP_1: usize = 556;
const AP_2: usize = 441;
const AP_3: usize = 341;
const AP_4: usize = 225;

pub struct Freeverb {
    comb_l1: Comb<COMB_1>,
    comb_l2: Comb<COMB_2>,
    comb_l3: Comb<COMB_3>,
    comb_l4: Comb<COMB_4>,
    comb_l5: Comb<COMB_5>,
    comb_l6: Comb<COMB_6>,
    comb_l7: Comb<COMB_7>,
    comb_l8: Comb<COMB_8>,

    comb_r1: Comb<{ COMB_1 + STEREO_SPREAD }>,
    comb_r2: Comb<{ COMB_2 + STEREO_SPREAD }>,
    comb_r3: Comb<{ COMB_3 + STEREO_SPREAD }>,
    comb_r4: Comb<{ COMB_4 + STEREO_SPREAD }>,
    comb_r5: Comb<{ COMB_5 + STEREO_SPREAD }>,
    comb_r6: Comb<{ COMB_6 + STEREO_SPREAD }>,
    comb_r7: Comb<{ COMB_7 + STEREO_SPREAD }>,
    comb_r8: Comb<{ COMB_8 + STEREO_SPREAD }>,

    ap_l1: Allpass<AP_1>,
    ap_l2: Allpass<AP_2>,
    ap_l3: Allpass<AP_3>,
    ap_l4: Allpass<AP_4>,

    ap_r1: Allpass<{ AP_1 + STEREO_SPREAD }>,
    ap_r2: Allpass<{ AP_2 + STEREO_SPREAD }>,
    ap_r3: Allpass<{ AP_3 + STEREO_SPREAD }>,
    ap_r4: Allpass<{ AP_4 + STEREO_SPREAD }>,

    gain: f32,
    roomsize: f32,
    damp: f32,
    wet: f32,
    wet1: f32,
    wet2: f32,
    dry: f32,
    width: f32,
    freeze: bool,
}

impl Freeverb {
    pub const fn new() -> Self {
        Self {
            comb_l1: Comb::new(),
            comb_l2: Comb::new(),
            comb_l3: Comb::new(),
            comb_l4: Comb::new(),
            comb_l5: Comb::new(),
            comb_l6: Comb::new(),
            comb_l7: Comb::new(),
            comb_l8: Comb::new(),
            comb_r1: Comb::new(),
            comb_r2: Comb::new(),
            comb_r3: Comb::new(),
            comb_r4: Comb::new(),
            comb_r5: Comb::new(),
            comb_r6: Comb::new(),
            comb_r7: Comb::new(),
            comb_r8: Comb::new(),
            ap_l1: Allpass::new(),
            ap_l2: Allpass::new(),
            ap_l3: Allpass::new(),
            ap_l4: Allpass::new(),
            ap_r1: Allpass::new(),
            ap_r2: Allpass::new(),
            ap_r3: Allpass::new(),
            ap_r4: Allpass::new(),
            gain: FIXED_GAIN,
            roomsize: 0.5 * SCALE_ROOM + OFFSET_ROOM,
            damp: 0.5 * SCALE_DAMP,
            wet: 0.33 * SCALE_WET,
            wet1: 0.33 * SCALE_WET,
            wet2: 0.0,
            dry: 0.0,
            width: 1.0,
            freeze: false,
        }
    }

    pub fn init_defaults(&mut self) {
        self.mute();
        self.ap_l1.set_feedback(0.5);
        self.ap_l2.set_feedback(0.5);
        self.ap_l3.set_feedback(0.5);
        self.ap_l4.set_feedback(0.5);
        self.ap_r1.set_feedback(0.5);
        self.ap_r2.set_feedback(0.5);
        self.ap_r3.set_feedback(0.5);
        self.ap_r4.set_feedback(0.5);
        self.set_freeze(false);
        self.set_room_size(0.5);
        self.set_damp(0.5);
        self.set_wet(0.35);
        self.set_dry(0.5);
        self.set_width(1.0);
    }

    pub fn mute(&mut self) {
        self.comb_l1.mute();
        self.comb_l2.mute();
        self.comb_l3.mute();
        self.comb_l4.mute();
        self.comb_l5.mute();
        self.comb_l6.mute();
        self.comb_l7.mute();
        self.comb_l8.mute();
        self.comb_r1.mute();
        self.comb_r2.mute();
        self.comb_r3.mute();
        self.comb_r4.mute();
        self.comb_r5.mute();
        self.comb_r6.mute();
        self.comb_r7.mute();
        self.comb_r8.mute();
        self.ap_l1.mute();
        self.ap_l2.mute();
        self.ap_l3.mute();
        self.ap_l4.mute();
        self.ap_r1.mute();
        self.ap_r2.mute();
        self.ap_r3.mute();
        self.ap_r4.mute();
    }

    fn update(&mut self) {
        self.wet1 = self.wet * (self.width * 0.5 + 0.5);
        self.wet2 = self.wet * ((1.0 - self.width) * 0.5);

        let (room, damp, gain) = if self.freeze {
            (1.0, 0.0, 0.0)
        } else {
            (self.roomsize, self.damp, FIXED_GAIN)
        };
        self.gain = gain;

        self.comb_l1.set_feedback(room);
        self.comb_l2.set_feedback(room);
        self.comb_l3.set_feedback(room);
        self.comb_l4.set_feedback(room);
        self.comb_l5.set_feedback(room);
        self.comb_l6.set_feedback(room);
        self.comb_l7.set_feedback(room);
        self.comb_l8.set_feedback(room);

        self.comb_r1.set_feedback(room);
        self.comb_r2.set_feedback(room);
        self.comb_r3.set_feedback(room);
        self.comb_r4.set_feedback(room);
        self.comb_r5.set_feedback(room);
        self.comb_r6.set_feedback(room);
        self.comb_r7.set_feedback(room);
        self.comb_r8.set_feedback(room);

        self.comb_l1.set_damp(damp);
        self.comb_l2.set_damp(damp);
        self.comb_l3.set_damp(damp);
        self.comb_l4.set_damp(damp);
        self.comb_l5.set_damp(damp);
        self.comb_l6.set_damp(damp);
        self.comb_l7.set_damp(damp);
        self.comb_l8.set_damp(damp);

        self.comb_r1.set_damp(damp);
        self.comb_r2.set_damp(damp);
        self.comb_r3.set_damp(damp);
        self.comb_r4.set_damp(damp);
        self.comb_r5.set_damp(damp);
        self.comb_r6.set_damp(damp);
        self.comb_r7.set_damp(damp);
        self.comb_r8.set_damp(damp);
    }

    pub fn set_room_size(&mut self, value: f32) {
        self.roomsize = value * SCALE_ROOM + OFFSET_ROOM;
        self.update();
    }

    pub fn set_damp(&mut self, value: f32) {
        self.damp = value * SCALE_DAMP;
        self.update();
    }

    pub fn set_wet(&mut self, value: f32) {
        self.wet = value * SCALE_WET;
        self.update();
    }

    pub fn set_dry(&mut self, value: f32) {
        self.dry = value * SCALE_DRY;
    }

    pub fn set_width(&mut self, value: f32) {
        self.width = value;
        self.update();
    }

    pub fn set_freeze(&mut self, freeze: bool) {
        self.freeze = freeze;
        self.update();
    }

    #[inline(always)]
    pub fn process_sample(&mut self, in_l: f32, in_r: f32) -> (f32, f32) {
        let input = (in_l + in_r) * self.gain;

        let mut out_l = self.comb_l1.process(input)
            + self.comb_l2.process(input)
            + self.comb_l3.process(input)
            + self.comb_l4.process(input)
            + self.comb_l5.process(input)
            + self.comb_l6.process(input)
            + self.comb_l7.process(input)
            + self.comb_l8.process(input);

        let mut out_r = self.comb_r1.process(input)
            + self.comb_r2.process(input)
            + self.comb_r3.process(input)
            + self.comb_r4.process(input)
            + self.comb_r5.process(input)
            + self.comb_r6.process(input)
            + self.comb_r7.process(input)
            + self.comb_r8.process(input);

        out_l = self.ap_l1.process(out_l);
        out_l = self.ap_l2.process(out_l);
        out_l = self.ap_l3.process(out_l);
        out_l = self.ap_l4.process(out_l);

        out_r = self.ap_r1.process(out_r);
        out_r = self.ap_r2.process(out_r);
        out_r = self.ap_r3.process(out_r);
        out_r = self.ap_r4.process(out_r);

        let l = out_l * self.wet1 + out_r * self.wet2 + in_l * self.dry;
        let r = out_r * self.wet1 + out_l * self.wet2 + in_r * self.dry;
        (l, r)
    }

    pub fn process_block(&mut self, in_l: &[f32], in_r: &[f32], out_l: &mut [f32], out_r: &mut [f32]) {
        let n = in_l.len().min(in_r.len()).min(out_l.len()).min(out_r.len());
        let mut i = 0;
        while i < n {
            let (l, r) = self.process_sample(in_l[i], in_r[i]);
            out_l[i] = l;
            out_r[i] = r;
            i += 1;
        }
    }
}
