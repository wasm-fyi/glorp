module corpus;

const char[] XML_POM =
`<?xml version="1.0" encoding="UTF-8"?>
<!-- Build manifest for glorp-xml -->
<project xmlns="http://maven.apache.org/POM/4.0.0" version="4.0.0">
  <groupId>fyi.wasm.glorp</groupId>
  <artifactId>xml-simd128-scanner</artifactId>
  <version>2.0.1</version>
  <description>Fast &amp; compact zero-copy XML &lt;tag&gt; parser &#x2605;</description>
  <properties>
    <target>wasm2</target>
    <simd>true</simd>
  </properties>
  <dependencies>
    <dependency scope="compile" optional="false">
      <groupId>org.wasm</groupId>
      <artifactId>simd128-core</artifactId>
      <version>1.4.0</version>
    </dependency>
    <dependency scope="test" optional="true">
      <groupId>org.junit</groupId>
      <artifactId>junit-jupiter</artifactId>
      <version>5.10.2</version>
    </dependency>
  </dependencies>
  <notes><![CDATA[raw <tag> & "unparsed" CDATA block!]]></notes>
</project>`;

const char[] XML_SVG =
`<?xml version="1.0" encoding="UTF-8"?>
<svg xmlns="http://www.w3.org/2000/svg" width="640" height="480" viewBox="0 0 640 480">
  <defs>
    <linearGradient id="grad1" x1="0%" y1="0%" x2="100%" y2="100%">
      <stop offset="0%" stop-color="#1e293b"/>
      <stop offset="100%" stop-color="#0f172a"/>
    </linearGradient>
  </defs>
  <g id="layer-main" opacity="0.95">
    <rect x="10" y="10" width="620" height="460" rx="12" fill="url(#grad1)"/>
    <path d="M 40 240 C 120 80, 280 400, 580 180" stroke="#38bdf8" stroke-width="4" fill="none"/>
    <text x="320" y="42" text-anchor="middle">Wasm 2.0 &amp; SIMD128 &quot;Benchmark&quot;</text>
  </g>
</svg>`;

const char[] XML_RSS =
`<rss version="2.0">
  <channel>
    <title>Glorp Feed &amp; Releases</title>
    <link>https://wasm.fyi/feed</link>
    <item id="101" category="parsing">
      <title>SIMD128 &lt;Scanner&gt; &apos;v2&apos;</title>
      <summary>Achieves &#65;&#66;&#67; high throughput with zero-copy slices.</summary>
    </item>
    <item id="102" category="serialization">
      <title>Bulk-Memory Slice Pool</title>
      <summary>Copies entity-decoded strings with memory.copy.</summary>
    </item>
  </channel>
</rss>`;

const char[] XML_MALFORMED = `<root><child></other></root>`;
