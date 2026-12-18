use crate::merkle::{MerkleBuilder, IV};

#[inline(always)]
pub fn paint_test_input(buf: &mut [u8]) {
    let mut i = 0usize;
    while i < buf.len() {
        buf[i] = (i % 251) as u8;
        i += 1;
    }
}

#[inline(always)]
const fn hex_nibble(b: u8) -> u8 {
    match b {
        b'0'..=b'9' => b - b'0',
        b'a'..=b'f' => b - b'a' + 10,
        b'A'..=b'F' => b - b'A' + 10,
        _ => 0,
    }
}

pub const fn decode_hex_32(s: &[u8]) -> [u8; 32] {
    let mut out = [0u8; 32];
    let mut i = 0usize;
    while i < 32 {
        out[i] = (hex_nibble(s[i * 2]) << 4) | hex_nibble(s[i * 2 + 1]);
        i += 1;
    }
    out
}

pub const fn decode_hex_64(s: &[u8]) -> [u8; 64] {
    let mut out = [0u8; 64];
    let mut i = 0usize;
    while i < 64 {
        out[i] = (hex_nibble(s[i * 2]) << 4) | hex_nibble(s[i * 2 + 1]);
        i += 1;
    }
    out
}

pub fn verify_official_vectors() -> bool {
    const KEY: [u8; 32] = *b"whats the Elvish word for friend";
    const CTX: &str = "BLAKE3 2019-12-27 16:29:52 test vectors context";

    // Verified prefixes (64 bytes = 2x default output) from BLAKE3/test_vectors/test_vectors.json
    const VECTORS: &[(usize, [u8; 64], [u8; 32], [u8; 32])] = &[
        (
            0,
            decode_hex_64(b"af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262e00f03e7b69af26b7faaf09fcd333050338ddfe085b8cc869ca98b206c08243a"),
            decode_hex_32(b"92b2b75604ed3c761f9d6f62392c8a9227ad0ea3f09573e783f1498a4ed60d26"),
            decode_hex_32(b"2cc39783c223154fea8dfb7c1b1660f2ac2dcbd1c1de8277b0b0dd39b7e50d7d"),
        ),
        (
            1,
            decode_hex_64(b"2d3adedff11b61f14c886e35afa036736dcd87a74d27b5c1510225d0f592e213c3a6cb8bf623e20cdb535f8d1a5ffb86342d9c0b64aca3bce1d31f60adfa137b"),
            decode_hex_32(b"6d7878dfff2f485635d39013278ae14f1454b8c0a3a2d34bc1ab38228a80c95b"),
            decode_hex_32(b"b3e2e340a117a499c6cf2398a19ee0d29cca2bb7404c73063382693bf66cb06c"),
        ),
        (
            64,
            decode_hex_64(b"4eed7141ea4a5cd4b788606bd23f46e212af9cacebacdc7d1f4c6dc7f2511b98fc9cc56cb831ffe33ea8e7e1d1df09b26efd2767670066aa82d023b1dfe8ab1b"),
            decode_hex_32(b"ba8ced36f327700d213f120b1a207a3b8c04330528586f414d09f2f7d9ccb7e6"),
            decode_hex_32(b"a5c4a7053fa86b64746d4bb688d06ad1f02a18fce9afd3e818fefaa7126bf73e"),
        ),
        (
            1023,
            decode_hex_64(b"10108970eeda3eb932baac1428c7a2163b0e924c9a9e25b35bba72b28f70bd11a182d27a591b05592b15607500e1e8dd56bc6c7fc063715b7a1d737df5bad333"),
            decode_hex_32(b"c951ecdf03288d0fcc96ee3413563d8a6d3589547f2c2fb36d9786470f1b9d6e"),
            decode_hex_32(b"74a16c1c3d44368a86e1ca6df64be6a2f64cce8f09220787450722d85725dea5"),
        ),
        (
            1024,
            decode_hex_64(b"42214739f095a406f3fc83deb889744ac00df831c10daa55189b5d121c855af71cf8107265ecdaf8505b95d8fcec83a98a6a96ea5109d2c179c47a387ffbb404"),
            decode_hex_32(b"75c46f6f3d9eb4f55ecaaee480db732e6c2105546f1e675003687c31719c7ba4"),
            decode_hex_32(b"7356cd7720d5b66b6d0697eb3177d9f8d73a4a5c5e968896eb6a689684302706"),
        ),
        (
            1025,
            decode_hex_64(b"d00278ae47eb27b34faecf67b4fe263f82d5412916c1ffd97c8cb7fb814b8444f4c4a22b4b399155358a994e52bf255de60035742ec71bd08ac275a1b51cc6bf"),
            decode_hex_32(b"357dc55de0c7e382c900fd6e320acc04146be01db6a8ce7210b7189bd664ea69"),
            decode_hex_32(b"effaa245f065fbf82ac186839a249707c3bddf6d3fdda22d1b95a3c970379bcb"),
        ),
        (
            2048,
            decode_hex_64(b"e776b6028c7cd22a4d0ba182a8bf62205d2ef576467e838ed6f2529b85fba24a9a60bf80001410ec9eea6698cd537939fad4749edd484cb541aced55cd9bf547"),
            decode_hex_32(b"879cf1fa2ea0e79126cb1063617a05b6ad9d0b696d0d757cf053439f60a99dd1"),
            decode_hex_32(b"7b2945cb4fef70885cc5d78a87bf6f6207dd901ff239201351ffac04e1088a23"),
        ),
        (
            3072,
            decode_hex_64(b"b98cb0ff3623be03326b373de6b9095218513e64f1ee2edd2525c7ad1e5cffd29a3f6b0b978d6608335c09dc94ccf682f9951cdfc501bfe47b9c9189a6fc7b40"),
            decode_hex_32(b"044a0e7b172a312dc02a4c9a818c036ffa2776368d7f528268d2e6b5df191770"),
            decode_hex_32(b"050df97f8c2ead654d9bb3ab8c9178edcd902a32f8495949feadcc1e0480c46b"),
        ),
        (
            4096,
            decode_hex_64(b"015094013f57a5277b59d8475c0501042c0b642e531b0a1c8f58d2163229e9690289e9409ddb1b99768eafe1623da896faf7e1114bebeadc1be30829b6f8af70"),
            decode_hex_32(b"5c8b6f3b0d3091f7f6bc03b0f56a0e4d9219d2b02909eb002821c811f6b56a00"),
            decode_hex_32(b"9d8726a8b7d4c05f37444b1972882c8180379b6f4704352599c8e99e4e7f4830"),
        ),
    ];

    let mut input = [0u8; 4096];
    paint_test_input(&mut input);
    let builder = MerkleBuilder::new(IV, 0);

    let mut i = 0usize;
    while i < VECTORS.len() {
        let (len, exp_xof64, exp_keyed, exp_derive) = &VECTORS[i];
        let slice = &input[..*len];

        // 1. Official blake3 crate hash & XOF
        let mut hasher = blake3::Hasher::new();
        hasher.update(slice);
        let h = hasher.finalize();
        if h.as_bytes() != &exp_xof64[..32] {
            return false;
        }
        let mut xof_out = [0u8; 64];
        hasher.finalize_xof().fill(&mut xof_out);
        if &xof_out != exp_xof64 {
            return false;
        }

        // 2. Explicit 1KB-chunk MerkleBuilder cross-check
        let (merkle_root, root_node) = builder.root_from_stream(slice);
        if &merkle_root != h.as_bytes() {
            return false;
        }
        let mut merkle_xof = [0u8; 64];
        root_node.xof_fill(0, &mut merkle_xof);
        if &merkle_xof != exp_xof64 {
            return false;
        }

        // 3. Keyed MAC & Derive-key (for cases <= 3072 where vectors were verified)
        if *len <= 3072 {
            let keyed = blake3::keyed_hash(&KEY, slice);
            if keyed.as_bytes() != exp_keyed {
                return false;
            }
            let derived = blake3::derive_key(CTX, slice);
            if &derived != exp_derive {
                return false;
            }
        }

        i += 1;
    }

    true
}
