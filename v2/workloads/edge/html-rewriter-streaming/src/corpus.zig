pub const DOC_STOREFRONT: []const u8 =
    "<!DOCTYPE html>\n" ++
    "<html lang=\"en\">\n" ++
    "<head>\n" ++
    "  <meta charset=\"utf-8\">\n" ++
    "  <title>Edge Storefront</title>\n" ++
    "  <!-- INTERNAL: staging debug metadata -->\n" ++
    "  <!-- public copyright 2026 -->\n" ++
    "  <script src=\"/assets/app.js\" defer></script>\n" ++
    "  <script data-tracker=\"pixel\">console.log('<a>fake</a>');</script>\n" ++
    "  <script nonce=\"old-nonce-123\">window.__CFG__ = { html: '<a href=\"/ignored\">x</a>' };</script>\n" ++
    "</head>\n" ++
    "<body>\n" ++
    "  <header class='top-nav'>\n" ++
    "    <a href=\"/products\" class=\"nav-link\">Products</a>\n" ++
    "    <a href=\"https://partner.example.com/deals?ref=home&utm=edge\" target=\"_blank\">Partner Deals</a>\n" ++
    "    <a href='/docs/guide'>Docs</a>\n" ++
    "  </header>\n" ++
    "  <main>\n" ++
    "    <section class=\"hero\">\n" ++
    "      <img src=\"/img/hero.jpg\" srcset=\"/img/hero-400.jpg 400w, /img/hero-800.jpg?q=85 800w, /img/hero-1600.jpg 1600w\" alt=\"Hero\" />\n" ++
    "      <p>Fast edge streaming HTML5 rewrite across arbitrary chunk boundaries.</p>\n" ++
    "    </section>\n" ++
    "    <article class=\"grid\">\n" ++
    "      <div class=\"card\"><img src='/img/item1.png' srcset='/img/item1-1x.png 1x, /img/item1-2x.png 2x' loading=lazy><a href=\"/item/1\">Item One</a></div>\n" ++
    "      <div class=\"card\"><img src='/img/item2.png' srcset='/img/item2-320.jpg 320w, /img/item2-640.jpg 640w'><a href=\"https://cdn.example.org/item/2\">Item Two</a></div>\n" ++
    "      <div class=\"card\"><img src='/img/item3.png' srcset='/img/item3-320.jpg 320w, /img/item3-960.jpg 960w'><a href=\"/item/3\">Item Three</a></div>\n" ++
    "    </article>\n" ++
    "  </main>\n" ++
    "  <style>.hero > a { color: #112233; content: \"<img src='fake'>\"; }</style>\n" ++
    "</body>\n" ++
    "</html>\n";

pub const DOC_ARTICLE: []const u8 =
    "<!DOCTYPE html><html><head><title>Edge Blog</title>" ++
    "<script src=\"/js/bundle.js\" async></script>" ++
    "<script data-tracker=\"analytics\">track('<script>nested</script>');</script>" ++
    "</head><body>" ++
    "<nav><a href=\"/\" data-active>Home</a><a href=\"https://ext.example.net/rss?fmt=atom\" target=\"_blank\" rel=\"me\">RSS</a></nav>" ++
    "<figure><img src=\"/media/chart.png\" srcset=\"/media/chart-600.png 600w, /media/chart-1200.png 1200w\" alt=\"Latency Chart\"></figure>" ++
    "<p>Edge workers rewrite attributes &amp; inject CSP nonces with zero buffering delay.</p>" ++
    "</body></html>";
