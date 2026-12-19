// Deterministic XML Sitemap / SitemapIndex / Atom Feed corpus generator in static memory

export const CORPUS_CAP: i32 = 131072;
export const CORPUS_PTR: usize = memory.data(131072);

class Writer {
  pos: i32 = 0;

  @inline
  reset(): void {
    this.pos = 0;
  }

  @inline
  pushByte(b: u8): void {
    if (this.pos < CORPUS_CAP) {
      store<u8>(CORPUS_PTR + <usize>this.pos, b);
      this.pos++;
    }
  }

  pushStr(s: string): void {
    const n = s.length;
    for (let i = 0; i < n && this.pos < CORPUS_CAP; i++) {
      store<u8>(CORPUS_PTR + <usize>this.pos, <u8>s.charCodeAt(i));
      this.pos++;
    }
  }

  pushUint(v: u32): void {
    if (v == 0) {
      this.pushByte(0x30);
      return;
    }
    let tmp = v;
    let digits: i32 = 0;
    let buf: u64 = 0;
    while (tmp > 0) {
      const d = tmp % 10;
      buf = (buf << 8) | <u64>(0x30 + d);
      tmp /= 10;
      digits++;
    }
    for (let i = 0; i < digits; i++) {
      this.pushByte(<u8>(buf & 0xff));
      buf >>= 8;
    }
  }

  pushTwoDigits(v: u32): void {
    this.pushByte(<u8>(0x30 + ((v / 10) % 10)));
    this.pushByte(<u8>(0x30 + (v % 10)));
  }
}

const W = new Writer();

export function buildXmlCorpus(): i32 {
  W.reset();

  // 1. SitemapIndex document
  W.pushStr('<?xml version="1.0" encoding="UTF-8"?>\n');
  W.pushStr('<sitemapindex xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n');
  for (let i: u32 = 0; i < 12; i++) {
    W.pushStr('  <sitemap><loc>https://CDN.Example.ORG:443/sitemaps/shard-');
    W.pushUint(i);
    W.pushStr('.xml?v=2&amp;fmt=xml</loc><lastmod>2026-');
    W.pushTwoDigits((i % 12) + 1);
    W.pushStr('-');
    W.pushTwoDigits(((i * 3) % 27) + 1);
    W.pushStr('T12:30:00Z</lastmod></sitemap>\n');
  }
  W.pushStr('</sitemapindex>\n');

  // 2. Main Urlset document with xhtml:link alternates, entities, dot segments, and fault-injection cases
  W.pushStr('<?xml version="1.0" encoding="UTF-8"?>\n');
  W.pushStr('<!-- Edge crawler feed shard #01 -->\n');
  W.pushStr('<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9" xmlns:xhtml="http://www.w3.org/1999/xhtml">\n');

  for (let i: u32 = 0; i < 240; i++) {
    const region = i % 4;
    W.pushStr('  <url>\n');
    if (i == 47) {
      // Malformed scheme -> caught via Wasm 3.0 exceptions
      W.pushStr('    <loc>ftp://bad.example.com/internal/secret</loc>\n');
    } else if (i == 113) {
      // Userinfo spoofing -> caught via Wasm 3.0 exceptions
      W.pushStr('    <loc>https://admin@spoof.example.com/panel</loc>\n');
    } else if (i == 179) {
      // Port overflow -> caught via Wasm 3.0 exceptions
      W.pushStr('    <loc>https://edge.example.com:99999/overflow</loc>\n');
    } else {
      W.pushStr(region == 0 ? '    <loc>HTTPS://Shop.Example.COM:443/' : '    <loc>https://docs.example.com/');
      W.pushStr('cat/v2/../');
      W.pushStr(region == 1 ? '%7eauthor%2f' : './');
      W.pushStr('item-');
      W.pushUint(i);
      W.pushStr('?sort=asc&amp;page=');
      W.pushUint((i % 7) + 1);
      W.pushStr('#top</loc>\n');
    }

    W.pushStr('    <lastmod>2026-');
    W.pushTwoDigits(((i * 5) % 12) + 1);
    W.pushStr('-');
    W.pushTwoDigits(((i * 7) % 28) + 1);
    W.pushStr('</lastmod>\n');
    W.pushStr('    <changefreq>');
    W.pushStr((i & 1) == 0 ? 'daily' : 'weekly');
    W.pushStr('</changefreq>\n');

    // Alternate xhtml:link tags
    W.pushStr('    <xhtml:link rel="alternate" hreflang="en-us" href="https://shop.example.com/en/item-');
    W.pushUint(i);
    W.pushStr('?ref=alt&amp;loc=us"/>\n');
    W.pushStr('    <xhtml:link rel="alternate" hreflang="ja-jp" href="https://shop.example.com/ja/item-');
    W.pushUint(i);
    W.pushStr('"/>\n');

    if (i == 95) {
      // Deliberate tag mismatch -> caught & unwound via Wasm 3.0 exceptions
      W.pushStr('    <badtag></wrongtag>\n');
    }
    if ((i % 25) == 0) {
      W.pushStr('    <note><![CDATA[skip <loc>inside cdata</loc> & entities]]></note>\n');
    }
    W.pushStr('  </url>\n');
  }
  W.pushStr('</urlset>\n');

  // 3. Atom Syndication Feed document
  W.pushStr('<?xml version="1.0" encoding="utf-8"?>\n');
  W.pushStr('<feed xmlns="http://www.w3.org/2005/Atom">\n');
  W.pushStr('  <title>Edge Release Feed</title>\n');
  W.pushStr('  <link rel="self" href="https://releases.example.com/atom.xml"/>\n');
  for (let i: u32 = 0; i < 80; i++) {
    W.pushStr('  <entry>\n');
    W.pushStr('    <id>urn:uuid:edge-');
    W.pushUint(1000 + i);
    W.pushStr('</id>\n');
    W.pushStr('    <title>Release &amp; Patch #');
    W.pushUint(i);
    W.pushStr('</title>\n');
    W.pushStr('    <updated>2026-');
    W.pushTwoDigits((i % 12) + 1);
    W.pushStr('-');
    W.pushTwoDigits(((i * 3) % 28) + 1);
    W.pushStr('T08:15:00Z</updated>\n');
    W.pushStr('    <link rel="alternate" type="text/html" href="http://blog.example.com:80/posts/./rel-');
    W.pushUint(i);
    W.pushStr('"/>\n');
    W.pushStr('  </entry>\n');
  }
  W.pushStr('</feed>\n');

  return W.pos;
}
