/// Multilingual paragraph corpus exercising UAX #29 grapheme clusters,
/// UAX #15 normalization, UAX #9 bidirectional reordering + isolates + mirrors,
/// UAX #24 script itemization, UAX #14 line breaking, Arabic contextual joining,
/// Latin/Arabic ligatures, mark-to-base anchoring, CJK kinsoku, and emoji ZWJ.
pub struct ParagraphCase {
    pub id: u32,
    pub base_rtl: Option<bool>,
    pub justify: bool,
    pub text: &'static str,
}

pub const CORPUS: &[ParagraphCase] = &[
    ParagraphCase {
        id: 1,
        base_rtl: Some(false),
        justify: true,
        text: "Typography engines must handle difficult offline workflows, waffle-iron ligatures, \
               Throttle kerning (AV, To, We, Yo, VA), decomposed accents like cafe\u{0301} and \
               re\u{0301}sume\u{0301}, em-dashes\u{2014}without awkward orphans\u{2014}and \
               hyphenated compounds such as cross-platform OpenType-shaping pipelines.",
    },
    ParagraphCase {
        id: 2,
        base_rtl: None,
        justify: true,
        text: "\u{0627}\u{0644}\u{062a}\u{0634}\u{0643}\u{064a}\u{0644} \u{0648}\u{0627}\u{0644}\u{062a}\u{0635}\u{0645}\u{064a}\u{0645} \u{0627}\u{0644}\u{0645}\u{0639}\u{0627}\u{0635}\u{0631}: \u{064a}\u{064f}\u{0639}\u{0627}\u{0644}\u{0650}\u{062c}\u{064f} \u{0645}\u{064f}\u{062d}\u{0631}\u{0651}\u{0650}\u{0643}\u{064f} WebAssembly 3.0 \u{0627}\u{0644}\u{0646}\u{0635}\u{0648}\u{0635}\u{064e} \u{0627}\u{0644}\u{0639}\u{0631}\u{0628}\u{064a}\u{0629}\u{064e} \u{0645}\u{0639} \u{0627}\u{0644}\u{0623}\u{0631}\u{0642}\u{0627}\u{0645} (2026-12-18) \u{0648}\u{0644}\u{0627} \u{064a}\u{062a}\u{0631}\u{0643} \u{0627}\u{0644}\u{0623}\u{0644}\u{0641} \u{0648}\u{0627}\u{0644}\u{0644}\u{0627}\u{0645} \u{0644}\u{0623}\u{0646}\u{0651} \u{0627}\u{0644}\u{0625}\u{0635}\u{062f}\u{0627}\u{0631} HTTP/3 \u{064a}\u{062f}\u{0639}\u{0645} \u{0627}\u{0644}\u{0644}\u{063a}\u{0627}\u{062a} \u{0627}\u{0644}\u{0645}\u{062a}\u{0639}\u{062f}\u{062f}\u{0629}!",
    },
    ParagraphCase {
        id: 3,
        base_rtl: Some(true),
        justify: true,
        text: "\u{05e9}\u{05b8}\u{05c1}\u{05dc}\u{05d5}\u{05b9}\u{05dd} \u{05e2}\u{05d5}\u{05b9}\u{05dc}\u{05b8}\u{05dd}! \u{2066}Bidirectional Isolate (LTR [inner {123 + 456}])\u{2069} \u{05d5}\u{05d2}\u{05dd} \u{2067}\u{05e7}\u{05d8}\u{05e2} \u{05de}\u{05e7}\u{05d5}\u{05e0}\u{05df} (\u{05e1}\u{05e2}\u{05d9}\u{05e3} 42-A) \u{05e2}\u{05dd} \u{05e1}\u{05d5}\u{05d2}\u{05e8}\u{05d9}\u{05d9}\u{05dd} \u{05de}\u{05e9}\u{05d5}\u{05e7}\u{05e4}\u{05d9}\u{05dd}\u{2069} \u{05dc}\u{05d1}\u{05d3}\u{05d9}\u{05e7}\u{05ea} UAX #9.",
    },
    ParagraphCase {
        id: 4,
        base_rtl: Some(false),
        justify: true,
        text: "\u{65e5}\u{672c}\u{8a9e}\u{306e}\u{7d44}\u{7248}\u{3067}\u{306f}\u{3001}\u{300c}\u{7981}\u{5247}\u{51e6}\u{7406}\u{300d}\u{3068}OpenType\u{30b7}\u{30a7}\u{30fc}\u{30d4}\u{30f3}\u{30b0}\u{3092}\u{9ad8}\u{901f}\u{306b}\u{51e6}\u{7406}\u{3057}\u{307e}\u{3059}\u{3002}\u{4e2d}\u{6587}\u{6392}\u{7248}\u{4e0e}Latin\u{6df7}\u{6392}\u{ff08}version 3.0\u{ff09}\u{9700}\u{8981}\u{7cbe}\u{786e}\u{7684}\u{65ad}\u{884c}\u{548c}\u{5b57}\u{8ddd}\u{8c03}\u{6574}\u{3002}",
    },
    ParagraphCase {
        id: 5,
        base_rtl: Some(false),
        justify: false,
        text: "Grapheme cluster stress: family \u{1f468}\u{200d}\u{1f469}\u{200d}\u{1f467}\u{200d}\u{1f466}, \
               technologist \u{1f469}\u{200d}\u{1f4bb}, rainbow \u{1f3f3}\u{fe0f}\u{200d}\u{1f308}, \
               regional flags \u{1f1ef}\u{1f1f5}\u{1f1fa}\u{1f1f8}, stacked diacritics a\u{0308}\u{0323}\u{0304} \
               and Hangul Jamo \u{1100}\u{1161}\u{11a8} must never split across line breaks!",
    },
    ParagraphCase {
        id: 6,
        base_rtl: None,
        justify: true,
        text: "Mixed script table: \u{0928}\u{092e}\u{0938}\u{094d}\u{0924}\u{0947} (Devanagari) | \
               \u{0645}\u{0631}\u{062d}\u{0628}\u{0627} \u{0628}\u{0627}\u{0644}\u{0639}\u{0627}\u{0644}\u{0645} (Arabic) | \
               \u{0391}\u{03bb}\u{03b3}\u{03cc}\u{03c1}\u{03b9}\u{03b8}\u{03bc}\u{03bf}\u{03c2} \u{2211}(x\u{2081}\u{2264}y\u{2082}) | \
               final-fidelity shuffling & baffling office affairs.",
    },
    ParagraphCase {
        id: 7,
        base_rtl: Some(false),
        justify: true,
        text: "Arabic contextual joining & mandatory Lam-Alef: \
               \u{0644}\u{0627} \u{0644}\u{0623} \u{0644}\u{0625} \u{0644}\u{0622} \
               \u{0628}\u{0650}\u{0633}\u{0652}\u{0645}\u{0650} \u{0643}\u{062a}\u{0627}\u{0628}\u{0627}\u{062a} \
               \u{0645}\u{0640}\u{0640}\u{0640}\u{062f}\u{0648}\u{0646}\u{0629} \
               \u{0627}\u{0644}\u{062e}\u{0637}\u{0648}\u{0637} \u{0627}\u{0644}\u{0631}\u{0642}\u{0645}\u{064a}\u{0629} \
               with embedded LTR formula f(x) = a*x^2 + b*x + c and RTL quote \u{2067}\u{00ab}\u{0642}\u{0648}\u{0644} \u{0645}\u{0623}\u{062b}\u{0648}\u{0631}\u{00bb}\u{2069}.",
    },
    ParagraphCase {
        id: 8,
        base_rtl: Some(false),
        justify: true,
        text: "Optical kerning matrix verification: AVATAR WAVEFORM YOYO TAWNY FAWN PAVE VOWEL \
               LTYW To Ta Te Ti Tr Tu Tw Ty Va Ve Vo Wa We Wi Wo Ya Ye Yo \
               affiliated efficient fluffy baffle offline differential amplification.",
    },
];

/// Constructs a synthetic deep bidi isolate/embedding stress paragraph (> 125 levels)
/// to exercise Wasm 3.0 native exception recovery on UAX #9 BD2 overflow.
pub fn build_deep_bidi_stress_paragraph() -> String {
    let mut s = String::with_capacity(640);
    s.push_str("Deep Bidi BD2 guard test: ");
    for i in 0..134 {
        if i % 2 == 0 {
            s.push('\u{2067}'); // RLI
            s.push('\u{0627}');
        } else {
            s.push('\u{2066}'); // LRI
            s.push('A');
        }
    }
    s.push_str(" CORE-42 ");
    for _ in 0..134 {
        s.push('\u{2069}'); // PDI
    }
    s.push_str(" recovered cleanly.");
    s
}
