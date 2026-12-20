module main;

import fnv128;
import url_norm;
import vary_norm;

@nogc nothrow:

__gshared ubyte[4096] gArena;
__gshared ubyte[4096] gScratch;

struct CacheSample {
    const(char)[] method;
    const(char)[] url;
    const(char)[] vary;
    HeaderKV[4] headers;
    uint numHeaders;
}

private void buildCanonicalCacheKey(
    ref const(CacheSample) s,
    out Fnv128 digest,
    out uint keyLen,
) {
    uint pos = 0;
    foreach (c; s.method) {
        gArena[pos++] = cast(ubyte)c;
    }
    gArena[pos++] = ' ';
    pos += normalizeUrl(cast(const(ubyte)[])s.url, gArena[], pos, gScratch[]);
    pos += normalizeVarySubset(s.vary, s.headers[0 .. s.numHeaders], gArena[], pos, gScratch[]);

    digest.reset();
    digest.update(gArena[0 .. pos]);
    keyLen = pos;
}

private ulong mix64(ulong h, ulong v) {
    h ^= v;
    h *= 0x100000001b3UL;
    return h;
}

extern(C) ulong benchmark() {
    ulong checksum = 0xcbf29ce484222325UL;

    // Pairs of semantically equivalent CDN requests (dirty vs canonical) + distinct cache keys
    static immutable const(char)[][12] rawUrls = [
        "HTTPS://CDN.Example.COM:443/v2/assets/../images/%7Ehero%2d01.webp?utm_source=x&w=800&fmt=avif&fbclid=999",
        "https://cdn.example.com/v2/images/~hero-01.webp?fmt=avif&w=800",
        "http://API.Edge.IO:80//catalog/./items?sort=price&utm_medium=cpc&page=2&gclid=abc&q=edge+cache",
        "http://api.edge.io/catalog/items?page=2&q=edge%20cache&sort=price",
        "https://docs.example.org/guides/v1/wasm/../memory64/?lang=en%2dUS&_ga=12345&tab=overview#section-3",
        "https://docs.example.org/guides/v1/memory64/?lang=en-US&tab=overview",
        "https://media.cdn.net/vod/manifest.m3u8?utm_campaign=launch&bitrate=4000&codec=av1",
        "https://media.cdn.net/vod/manifest.m3u8?bitrate=4000&codec=av1",
        "https://shop.edge.dev/search?tag=wasm%2fcore&tag=gc&utm_content=btn&mc_cid=77",
        "https://shop.edge.dev/search?tag=gc&tag=wasm%2Fcore",
        "https://static.cdn.net/fonts/inter-var.woff2?v=4.0&yclid=555&utm_term=font",
        "https://static.cdn.net/fonts/inter-var.woff2?v=4.0",
    ];

    static immutable const(char)[][6] varySpecs = [
        "Accept-Encoding, Accept-Language, X-Device-Class",
        "x-device-class, accept-language, accept-encoding",
        "Accept-Encoding, Origin",
        "origin, accept-encoding",
        "Accept-Encoding, X-Region, Accept-Language",
        "accept-language, accept-encoding, x-region",
    ];

    for (uint round = 0; round < 24; round++) {
        for (uint p = 0; p < 6; p++) {
            CacheSample a, b;
            a.method = "GET";
            b.method = "GET";
            a.url = rawUrls[p * 2];
            b.url = rawUrls[p * 2 + 1];
            a.vary = varySpecs[(p * 2) % 6];
            b.vary = varySpecs[(p * 2 + 1) % 6];

            if ((round + p) % 3 == 0) {
                a.headers[0] = HeaderKV("Accept-Encoding", "gzip, deflate;q=0.5, br;q=1.0, zstd");
                b.headers[0] = HeaderKV("accept-encoding", "zstd, br, gzip, xz;q=0");
            } else {
                a.headers[0] = HeaderKV("Accept-Encoding", "gzip, br;q=0, identity");
                b.headers[0] = HeaderKV("accept-encoding", "gzip, identity");
            }
            a.headers[1] = HeaderKV("Accept-Language", "  EN-us  ");
            b.headers[1] = HeaderKV("accept-language", "en-US");
            a.headers[2] = HeaderKV("X-Device-Class", (round % 2 == 0) ? "  Mobile " : " Desktop ");
            b.headers[2] = HeaderKV("x-device-class", (round % 2 == 0) ? "mobile" : "desktop");
            a.headers[3] = HeaderKV("Origin", "HTTPS://APP.EXAMPLE.COM ");
            b.headers[3] = HeaderKV("origin", "https://app.example.com");
            a.numHeaders = 4;
            b.numHeaders = 4;

            Fnv128 da, db;
            uint la, lb;
            buildCanonicalCacheKey(a, da, la);
            buildCanonicalCacheKey(b, db, lb);

            // Equivalent dirty vs canonical CDN requests MUST produce identical FNV1a-128 digests!
            if (da.hi != db.hi || da.lo != db.lo || la != lb) {
                return 0xDEAD_BEEF_0000_0001UL ^ cast(ulong)p;
            }
            checksum = mix64(checksum, da.hi);
            checksum = mix64(checksum, da.lo);
            checksum = mix64(checksum, la);
        }
    }
    return checksum;
}
