// Embedded realistic SVG scene corpus exercising full CSS cascade + <use> shadow trees

pub fn get_svg_scenes() -> Array[String] {
  let scene1 =
    #|<svg id="dashboard" width="800" height="600" viewBox="0 0 400 300" color="#1e293b" font-size="12">
    #|  <style>
    #|    * { stroke-linejoin: round; }
    #|    svg > g.layer rect.card { fill: #f8fafc; stroke: #cbd5e1; stroke-width: 1.5; opacity: 0.96; }
    #|    #hero-card { fill: #0f172a !important; stroke: #38bdf8; stroke-width: 0.25em; }
    #|    g.panel > rect:first-child { stroke-linecap: round; }
    #|    g.panel > rect:nth-child(2n+1) { fill-opacity: 0.92; }
    #|    g.metrics path.spark[data-trend^="up"] { stroke: #10b981; stroke-width: 2.2; fill: none; }
    #|    g.metrics path.spark[data-trend$="warn"] { stroke: #f59e0b; stroke-dasharray: 4 2; fill: none; }
    #|    g.badges use.badge { color: #e11d48; opacity: 0.88; }
    #|    g.badges use.badge + use.badge { color: #2563eb; }
    #|    g.badges use.badge ~ use.muted { color: slategray; opacity: 0.55; }
    #|    g.icon-def path:not(.outline) { fill: currentColor; stroke: none; }
    #|    .hidden-node { display: none; }
    #|  </style>
    #|  <defs>
    #|    <g id="status-glyph" class="icon-def">
    #|      <circle cx="12" cy="12" r="10" class="outline" fill="none" stroke="currentColor" stroke-width="2"/>
    #|      <path d="M 7 12 L 10.5 15.5 L 17 8.5" stroke-linecap="round"/>
    #|    </g>
    #|    <symbol id="gauge-sym" viewBox="0 0 32 32">
    #|      <circle cx="16" cy="16" r="13" fill="none" stroke="currentColor" stroke-width="3"/>
    #|      <path d="M 16 16 L 23 9" stroke="crimson" stroke-width="2.5"/>
    #|    </symbol>
    #|  </defs>
    #|  <g class="layer panel" transform="translate(16, 20)" font-size="16">
    #|    <rect id="hero-card" class="card" x="0" y="0" width="180" height="110" fill="#ffffff" style="fill: #334155"/>
    #|    <rect class="card" x="196" y="0" width="180" height="110"/>
    #|    <rect class="card hidden-node" x="0" y="120" width="40" height="40"/>
    #|    <g class="metrics" transform="translate(12, 18) scale(1.2, 0.9)">
    #|      <path class="spark" data-trend="up-fast" d="M 0 60 L 20 52 L 40 48 L 60 30 L 80 24 L 100 10"/>
    #|      <path class="spark" data-trend="flat-warn" d="M 0 70 C 20 68 40 72 60 66 S 90 62 110 68"/>
    #|    </g>
    #|    <g class="badges" transform="translate(210, 18)">
    #|      <use class="badge" href="#status-glyph" x="0" y="0"/>
    #|      <use class="badge" href="#status-glyph" x="32" y="0" transform="rotate(15, 44, 12)"/>
    #|      <use class="muted" href="#gauge-sym" x="64" y="0" width="28" height="28"/>
    #|    </g>
    #|  </g>
    #|</svg>

  let scene2 =
    #|<svg id="schematic" width="640" height="480" viewBox="0 0 320 240" preserveAspectRatio="xMidYMid slice" color="navy">
    #|  <style>
    #|    :root { stroke-linecap: square; stroke-miterlimit: 6; }
    #|    g#bus > path { stroke: #0284c7; stroke-width: 2; fill: none; }
    #|    g#bus > path[data-role*="clk"] { stroke: crimson; stroke-dasharray: 6 3 2 3; }
    #|    symbol#nand-gate path.body { fill: #e2e8f0; stroke: currentColor; stroke-width: 1.8; }
    #|    symbol#nand-gate circle.bubble { fill: white; stroke: currentColor; stroke-width: 1.5; }
    #|    g.stage use[data-inv="true"] { color: teal; }
    #|    g.stage > g > use:last-child { color: orange; }
    #|  </style>
    #|  <defs>
    #|    <symbol id="nand-gate" viewBox="0 0 40 30">
    #|      <path class="body" d="M 2 2 L 18 2 C 28 2 28 28 18 28 L 2 28 Z"/>
    #|      <circle class="bubble" cx="31" cy="15" r="3.5"/>
    #|    </symbol>
    #|    <g id="gate-pair">
    #|      <use href="#nand-gate" x="0" y="0" width="40" height="30"/>
    #|      <use href="#nand-gate" x="50" y="10" width="40" height="30" transform="skewX(5)"/>
    #|    </g>
    #|  </defs>
    #|  <g id="bus" transform="translate(20, 20)">
    #|    <path data-role="data-0" d="M 0 15 H 90 V 45 H 180"/>
    #|    <path data-role="sys-clk" d="M 0 55 H 140 L 160 75 H 260"/>
    #|  </g>
    #|  <g class="stage" transform="matrix(1.0 0.05 -0.05 1.0 40 35)">
    #|    <use data-inv="true" href="#gate-pair" x="0" y="0"/>
    #|    <g transform="translate(120, 40)">
    #|      <use href="#nand-gate" x="0" y="0" width="40" height="30"/>
    #|      <use href="#nand-gate" x="0" y="45" width="40" height="30"/>
    #|    </g>
    #|  </g>
    #|</svg>

  let scene3 =
    #|<svg id="mandala" width="512" height="512" viewBox="-100 -100 200 200" color="#7c3aed">
    #|  <style>
    #|    g.ring > g.petal > path { fill: currentColor; fill-opacity: 0.35; stroke: currentColor; stroke-width: 1.2; fill-rule: evenodd; }
    #|    g.ring > g.petal:nth-child(odd) { color: gold; }
    #|    g.ring > g.petal:nth-child(even) { color: #ec4899; }
    #|    g.ring > g.petal > path + circle { fill: white; stroke: black; stroke-width: 0.8; }
    #|    g.core circle#center-dot { fill: crimson; visibility: visible; }
    #|  </style>
    #|  <defs>
    #|    <g id="petal-shape">
    #|      <path d="M 0 0 Q 18 -32 0 -64 Q -18 -32 0 0 Z M 0 -18 A 6 6 0 1 0 0 -30 A 6 6 0 1 0 0 -18 Z"/>
    #|      <circle cx="0" cy="-42" r="4"/>
    #|    </g>
    #|  </defs>
    #|  <g class="ring">
    #|    <g class="petal" transform="rotate(0)"><use href="#petal-shape" x="0" y="0"/></g>
    #|    <g class="petal" transform="rotate(45)"><use href="#petal-shape" x="0" y="0"/></g>
    #|    <g class="petal" transform="rotate(90)"><use href="#petal-shape" x="0" y="0"/></g>
    #|    <g class="petal" transform="rotate(135)"><use href="#petal-shape" x="0" y="0"/></g>
    #|    <g class="petal" transform="rotate(180)"><use href="#petal-shape" x="0" y="0"/></g>
    #|    <g class="petal" transform="rotate(225)"><use href="#petal-shape" x="0" y="0"/></g>
    #|    <g class="petal" transform="rotate(270)"><use href="#petal-shape" x="0" y="0"/></g>
    #|    <g class="petal" transform="rotate(315)"><use href="#petal-shape" x="0" y="0"/></g>
    #|  </g>
    #|  <g class="core">
    #|    <circle id="center-dot" cx="0" cy="0" r="10"/>
    #|  </g>
    #|</svg>

  [scene1, scene2, scene3]
}
