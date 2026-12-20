#include "corpus.h"
#include "glorp_shim.h"
#include <string.h>

static const char DOC_0[] =
    "<!DOCTYPE html PUBLIC \"-//W3C//DTD XHTML 1.0 Strict//EN\" \"http://www.w3.org/TR/xhtml1/DTD/xhtml1-strict.dtd\">\n"
    "<html lang=\"en\" data-theme='dark' data-env=prod data-env=override>\n"
    "<head>\n"
    "  <meta charset=\"utf-8\"/>\n"
    "  <title>Gl&ouml;rp &mdash; HTML5 &amp;amp; Entity Test &copy 2026 &NotEqualTilde;</title>\n"
    "  <style>body > div::before { content: \"</style-not-end> <b>x</b>\"; color: #112233; }</style>\n"
    "</head>\n"
    "<body>\n"
    "  <!-- Standard comment <!-- nested --> still comment --!>\n"
    "  <div id=main-panel class=\"box primary\" hidden data-href=\"/?a=1&copy=yes&copy;2\">\n"
    "    <p>Price: &euro;42&#x2013;50 &bull; Emoji: &#x1F680; &amp; C1: &#128;&#x99; &bad; &unknown123</p>\n"
    "    <textarea name=\"code\">&lt;div class=&quot;raw&quot;&gt;Hello &amp; &#65;&#x42;</textarea>\n"
    "    <script type=\"module\">\n"
    "      <!--\n"
    "      const s = '<script>console.log(\"</script>\")</script>';\n"
    "      if (a < b && c > d) { document.write('</notscript>'); }\n"
    "      -->\n"
    "    </script>\n"
    "    <svg viewBox=\"0 0 100 100\"><![CDATA[ <path d=\"M0,0 L10,10\"/> &amp; ]]></svg>\n"
    "  </div>\n"
    "</body></html>\n";

static const char DOC_1[] =
    "<!DoCtYpE html bogus-quirks>\n"
    "<?xml version=\"1.0\"?>\n"
    "<SECTION CLASS=\"HERO\" ID='top' disabled / checked>\n"
    "  <img src=\"/img?w=100&reg=1&reg;\" alt='A &apos;B&apos; &lsquo;C&rsquo;' />\n"
    "  <xmp><not-a-tag>&amp;</not-a-tag></xmp>\n"
    "  <p>Math: &forall;x &isin; S: x &le; &infin; &ne; 0 &nvlt; 1 &bne; 2</p>\n"
    "  <a href=https://example.org/p?x=1&y=2>link</a>\n"
    "  <!-- edge dash ---><!-- bang --!><!-- unclosed";

static const char DOC_2[] =
    "<table border=1 cellspacing=\"0\">\n"
    "  <thead><tr><th>Key</th><th>Val &alpha;+&beta;=&gamma;</th></tr></thead>\n"
    "  <tbody>\n"
    "    <tr><td>&#0;</td><td>&#x110000;&#xD800;&#x;&#;</td></tr>\n"
    "    <tr><td>&frac12;&times;&frac34;</td><td>&#x221E; &ThickSpace; &#9731;</td></tr>\n"
    "  </tbody>\n"
    "</table>\n"
    "<plaintext><never-closed><b>literal</b>&amp;";

static const char *const g_docs[] = { DOC_0, DOC_1, DOC_2 };
static const size_t g_doc_lens[] = { sizeof(DOC_0) - 1, sizeof(DOC_1) - 1, sizeof(DOC_2) - 1 };

size_t html5_corpus_count(void) {
    return sizeof(g_docs) / sizeof(g_docs[0]);
}

const char *html5_corpus_doc(size_t idx, size_t *out_len) {
    if (idx >= html5_corpus_count()) {
        *out_len = 0;
        return "";
    }
    *out_len = g_doc_lens[idx];
    return g_docs[idx];
}

char *html5_synth_large_doc(size_t *out_len) {
    size_t cap = 24576;
    char *buf = (char *)glorp_malloc(cap);
    size_t len = 0;

    static const char HDR[] = "<!DOCTYPE html><html><head><title>Synth &amp; Corpus</title></head><body>\n";
    memcpy(buf + len, HDR, sizeof(HDR) - 1);
    len += sizeof(HDR) - 1;

    uint64_t rng = 0x123456789ABCDEF0ULL;
    for (int row = 0; row < 140; row++) {
        uint64_t r = glorp_splitmix64(&rng);
        static const char P1[] = "<article class=\"card\" data-idx=";
        memcpy(buf + len, P1, sizeof(P1) - 1);
        len += sizeof(P1) - 1;
        buf[len++] = (char)('0' + (row / 100) % 10);
        buf[len++] = (char)('0' + (row / 10) % 10);
        buf[len++] = (char)('0' + row % 10);

        static const char P2[] = " data-kind='item'><header><h3>Item &copy; ";
        memcpy(buf + len, P2, sizeof(P2) - 1);
        len += sizeof(P2) - 1;

        static const char *const ents[] = { "&mdash;", "&hellip;", "&#x20AC;", "&#945;", "&copy;", "&le;" };
        const char *e = ents[r % 6];
        size_t elen = strlen(e);
        memcpy(buf + len, e, elen);
        len += elen;

        static const char P3[] = "</h3></header><p>Text &amp; &#x41;&#66; <span>ok</span></p>";
        memcpy(buf + len, P3, sizeof(P3) - 1);
        len += sizeof(P3) - 1;

        if ((row & 7) == 0) {
            static const char SC[] = "<script>var k = '<b>hi</b>'; if (x < 10) { y--; }</script>";
            memcpy(buf + len, SC, sizeof(SC) - 1);
            len += sizeof(SC) - 1;
        }
        static const char END[] = "</article>\n";
        memcpy(buf + len, END, sizeof(END) - 1);
        len += sizeof(END) - 1;
    }

    static const char FTR[] = "</body></html>";
    memcpy(buf + len, FTR, sizeof(FTR) - 1);
    len += sizeof(FTR) - 1;

    *out_len = len;
    return buf;
}
