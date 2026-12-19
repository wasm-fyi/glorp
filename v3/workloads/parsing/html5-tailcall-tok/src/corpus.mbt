///|
pub fn build_html5_corpus() -> Array[String] {
  [
    // 1. Full HTML5 document with DOCTYPE, <title> RCDATA, <style> RAWTEXT, <script> escaped comment, SVG self-closing, entities
    (
      #|<!DOCTYPE html PUBLIC "-//W3C//DTD HTML 4.01//EN" "http://www.w3.org/TR/html4/strict.dtd">
      #|<html lang="en" data-theme='dark' data-v=3>
      #|<head>
      #|  <meta charset=utf-8/>
      #|  <title>Glorp &amp; Wasm3 &#x3C;Benchmark&#62;</title>
      #|  <style type="text/css">body > main { color: #0ff; } /* <!-- not comment --> */</style>
      #|</head>
      #|<body>
      #|  <!-- Main layout container <!--- nested comment ---> -->
      #|  <header id="top" class='nav-bar' hidden>
      #|    <h1>HTML5 &quot;Tail-Call&quot; Tokenizer &lt;v3&gt;</h1>
      #|    <svg viewBox="0 0 16 16" width=16 height=16><path d="M0 0h16v16H0z"/></svg>
      #|  </header>
      #|  <script type="module">
      #|    <!-- if (a < b && b > c) { console.log("</div>"); } -->
      #|    const x = 1 < 2 ? "ok" : "</script>";
      #|  </script>
      #|  <section><![CDATA[raw <tag> &amp; data ]]> tail &unknown_ent text</section>
      #|</body>
      #|</html>
    ),
    // 2. Malformed & edge-case HTML5 fragment exercising bogus comments, unquoted attrs, ambiguous ampersands
    (
      #|<!DOCTYPE HTML>
      #|<div class=card data-json='{"k":"a&amp;b"}' data-url=https://example.org/?a=1&b=2>
      #|  <?xml version="1.0" encoding="UTF-8"?>
      #|  <!bogus-decl attr="1">
      #|  <p>Price: &#36;42.50 &amp; &#x20AC;39.00 &not_an_entity</p>
      #|  <ul><li>Item 1</li><li>Item 2</li></ul>
      #|  <!-- short --><!---->
      #|  <input type="checkbox" checked disabled value=yes/>
      #|</div>
    ),
  ]
}
