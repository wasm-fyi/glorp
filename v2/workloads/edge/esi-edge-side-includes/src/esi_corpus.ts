import { registerFragment, resetKV, setKV, KV_BUILTIN, KV_COOKIE, KV_HEADER, KV_QUERY } from "./buffers";

export function populateEdgeFragments(): void {
  registerFragment("/frag/header-vip", "<header class=\"vip\">Welcome VIP</header>", 200, 300);
  registerFragment("/frag/header-std", "<header class=\"std\">Welcome Guest</header>", 200, 600);
  registerFragment("/frag/nav-us", "<nav data-geo=\"US\"><a href=\"/deals\">Deals</a></nav>", 200, 300);
  registerFragment("/frag/nav-eu", "<nav data-geo=\"EU\"><a href=\"/privacy\">GDPR</a></nav>", 200, 300);
  registerFragment("/frag/nav-default", "<nav data-geo=\"GL\"><a href=\"/\">Home</a></nav>", 200, 300);
  registerFragment("/frag/recs-primary", "<section>Top Picks: [WasmEdge, CDN-KV]</section>", 503, 0);
  registerFragment("/frag/recs-cached", "<section>Cached Picks: [Static-Bundle]</section>", 200, 120);
  registerFragment("/frag/recs-broken", "", 500, 0);
  registerFragment("/frag/footer", "<footer>Edge CDN 2026</footer>", 200, 3600);
  registerFragment("/frag/banner-promo", "<div class=\"promo\">20% OFF</div>", 200, 60);
  registerFragment("/frag/banner-preview", "<div class=\"preview\">DRAFT MODE</div>", 200, 0);
}

export function setupRequestContext(profile: i32): void {
  resetKV();
  setKV(KV_BUILTIN, "HTTP_HOST", "shop.edge.example");
  if ((profile & 1) == 0) {
    setKV(KV_COOKIE, "tier", "vip");
    setKV(KV_COOKIE, "cart_items", "4");
  } else {
    setKV(KV_COOKIE, "tier", "guest");
    setKV(KV_COOKIE, "cart_items", "0");
  }

  if ((profile & 2) == 0) {
    setKV(KV_HEADER, "X-Geo", "US");
    setKV(KV_BUILTIN, "HTTP_USER_AGENT", "Mozilla/5.0 Chrome/130");
  } else {
    setKV(KV_HEADER, "X-Geo", "EU");
    setKV(KV_BUILTIN, "HTTP_USER_AGENT", "Mozilla/5.0 Mobile Safari");
  }

  if ((profile & 4) != 0) {
    setKV(KV_QUERY, "preview", "1");
    setKV(KV_QUERY, "rec_mode", "cached");
  } else {
    setKV(KV_QUERY, "preview", "0");
    setKV(KV_QUERY, "rec_mode", "primary");
  }
}

export const TEMPLATE_ECOMMERCE: string =
  "<!doctype html><html><body>" +
  "<esi:remove><div class=\"debug-only\">INTERNAL DEV TRACE</div></esi:remove>" +
  "<esi:inline name=\"/frag/inline-badge\" fetchable=\"no\"><span class=\"badge\">EDGE</span></esi:inline>" +
  "<esi:choose>" +
    "<esi:when test=\"$(HTTP_COOKIE{tier})=='vip' && $(HTTP_COOKIE{cart_items})>=2\">" +
      "<esi:include src=\"/frag/header-vip\"/>" +
    "</esi:when>" +
    "<esi:otherwise>" +
      "<esi:include src=\"/frag/header-std\"/>" +
    "</esi:otherwise>" +
  "</esi:choose>" +
  "<!--esi <esi:include src=\"/frag/inline-badge\"/> -->" +
  "<esi:vars><div data-host=\"$(HTTP_HOST)\" data-ua=\"$(HTTP_USER_AGENT)\" data-ab=\"$(HTTP_COOKIE{ab}|control)\"></div></esi:vars>" +
  "<esi:choose>" +
    "<esi:when test=\"$(HTTP_HEADER{X-Geo})=='EU'\"><esi:include src=\"/frag/nav-eu\"/></esi:when>" +
    "<esi:when test=\"$(HTTP_HEADER{X-Geo})=='US'\"><esi:include src=\"/frag/nav-us\"/></esi:when>" +
    "<esi:otherwise><esi:include src=\"/frag/nav-default\"/></esi:otherwise>" +
  "</esi:choose>" +
  "<esi:try>" +
    "<esi:attempt><esi:include src=\"/frag/recs-$(QUERY_STRING{rec_mode}|primary)\"/></esi:attempt>" +
    "<esi:except><esi:include src=\"/frag/recs-cached\" alt=\"/frag/footer\" onerror=\"continue\"/></esi:except>" +
  "</esi:try>" +
  "<esi:choose>" +
    "<esi:when test=\"$(QUERY_STRING{preview})=='1' || $(HTTP_USER_AGENT) has 'Chrome'\">" +
      "<esi:include src=\"/frag/banner-preview\" alt=\"/frag/banner-promo\"/>" +
    "</esi:when>" +
    "<esi:otherwise><esi:include src=\"/frag/banner-promo\"/></esi:otherwise>" +
  "</esi:choose>" +
  "<esi:include src=\"/frag/recs-broken\" alt=\"/frag/footer\" onerror=\"continue\"/>" +
  "<esi:include src=\"/frag/missing-optional\" onerror=\"continue\"/>" +
  "</body></html>";

export const TEMPLATE_PORTAL: string =
  "<article>" +
  "<esi:vars><h1>$(HTTP_HOST) [$(HTTP_HEADER{X-Geo})]</h1></esi:vars>" +
  "<esi:choose>" +
    "<esi:when test=\"!($(HTTP_COOKIE{tier})!='vip') && ($(QUERY_STRING{preview})!='1')\">" +
      "<p>VIP Live Feed</p><esi:include src=\"/frag/recs-cached\"/>" +
    "</esi:when>" +
    "<esi:when test=\"$(HTTP_HEADER{X-Geo})=='EU' && $(HTTP_COOKIE{cart_items})==0\">" +
      "<p>EU Guest Portal</p><esi:include src=\"/frag/nav-eu\"/>" +
    "</esi:when>" +
    "<esi:otherwise><p>Standard Feed</p><esi:include src=\"/frag/footer\"/></esi:otherwise>" +
  "</esi:choose>" +
  "<esi:remove>STRIPPED_BLOCK</esi:remove>" +
  "</article>";
