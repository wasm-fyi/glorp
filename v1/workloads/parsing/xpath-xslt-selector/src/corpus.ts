// Deterministic multi-namespace XML 1.0 corpus generator with entities, CDATA,
// processing instructions, comments, and deep hierarchical structures.
import { XML_BUF, MAX_XML_BYTES, setXmlLen } from "./arena";

let wPos: i32 = 0;

function emitLit(s: string): void {
  const n = s.length;
  const p = changetype<usize>(s);
  for (let i: i32 = 0; i < n; i++) {
    if (wPos < MAX_XML_BYTES) {
      store<u8>(XML_BUF + <usize>wPos, <u8>(load<u16>(p + (<usize>i << 1)) & 0xff));
      wPos += 1;
    }
  }
}

function emitInt(v: i32): void {
  if (v < 0) {
    emitLit("-");
    v = -v;
  }
  if (v == 0) {
    if (wPos < MAX_XML_BYTES) {
      store<u8>(XML_BUF + <usize>wPos, 48);
      wPos += 1;
    }
    return;
  }
  let tmp = v;
  const start = wPos;
  while (tmp > 0 && wPos < MAX_XML_BYTES) {
    store<u8>(XML_BUF + <usize>wPos, <u8>(48 + (tmp % 10)));
    wPos += 1;
    tmp = tmp / 10;
  }
  let lo = start;
  let hi = wPos - 1;
  while (lo < hi) {
    const c = load<u8>(XML_BUF + <usize>lo);
    store<u8>(XML_BUF + <usize>lo, load<u8>(XML_BUF + <usize>hi));
    store<u8>(XML_BUF + <usize>hi, c);
    lo += 1;
    hi -= 1;
  }
}

function lcg(s: u32): u32 {
  return s * 1664525 + 1013904223;
}

// Generates a realistic ~52 KiB multi-namespace XML 1.0 document for a given variant seed.
export function generateXmlCorpus(variant: i32): i32 {
  wPos = 0;
  let rng: u32 = 0x13579bdf + <u32>variant * 0x9e3779b9;

  emitLit("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n");
  emitLit("<!DOCTYPE catalog [ <!ELEMENT catalog ANY> ]>\n");
  emitLit("<?xml-stylesheet type=\"text/xsl\" href=\"ledger.xsl\"?>\n");
  emitLit("<!-- Multi-namespace enterprise invoice & catalog ledger -->\n");
  emitLit("<catalog xmlns=\"urn:glorp:catalog\" xmlns:inv=\"urn:glorp:invoice\" xmlns:tax=\"urn:glorp:tax\" xmlns:meta=\"urn:glorp:meta\" region=\"");
  if ((variant & 1) == 0) emitLit("eu-west-1");
  else emitLit("us-east-2");
  emitLit("\" version=\"2.");
  emitInt(variant);
  emitLit("\">\n");

  const numDepartments: i32 = 6;
  const invoicesPerDept: i32 = 7;

  for (let d: i32 = 0; d < numDepartments; d++) {
    emitLit("  <department id=\"DEPT-");
    emitInt(d + 1);
    emitLit("\" tier=\"");
    emitInt((d % 3) + 1);
    emitLit("\">\n");
    emitLit("    <title>Division &amp; Ops &lt;");
    emitInt(d + 1);
    emitLit("&gt; &#x20AC;Zone</title>\n");

    for (let k: i32 = 0; k < invoicesPerDept; k++) {
      rng = lcg(rng);
      const invNum = d * 100 + k + 1;
      const statusIdx = <i32>((rng >> 8) % 3);
      const priority = <i32>(((rng >> 12) % 4) + 1);

      emitLit("    <inv:invoice id=\"INV-");
      emitInt(invNum);
      emitLit("\" status=\"");
      if (statusIdx == 0) emitLit("approved");
      else if (statusIdx == 1) emitLit("pending");
      else emitLit("settled");
      emitLit("\" currency=\"");
      if ((k & 1) == 0) emitLit("EUR");
      else emitLit("USD");
      emitLit("\">\n");

      emitLit("      <meta:audit priority=\"");
      emitInt(priority);
      emitLit("\" reviewer=\"auditor-");
      emitInt(<i32>((rng >> 16) % 9) + 1);
      emitLit("\" verified=\"");
      emitLit((priority >= 2) ? "true" : "false");
      emitLit("\"/>\n");

      emitLit("      <inv:customer code=\"CUST-");
      emitInt(<i32>((rng >> 4) % 50) + 100);
      emitLit("\">Acme &amp; Co &quot;Branch ");
      emitInt(k + 1);
      emitLit("&quot;</inv:customer>\n");

      emitLit("      <inv:lines>\n");
      const itemCount = 3 + <i32>((rng >> 20) % 4);
      for (let m: i32 = 0; m < itemCount; m++) {
        rng = lcg(rng);
        const price = 10 + <i32>((rng >> 6) % 140);
        const qty = 1 + <i32>((rng >> 14) % 8);
        const taxable = ((rng >> 22) & 1) != 0;
        const vatPct = taxable ? (10 + <i32>((rng >> 18) % 15)) : 0;

        emitLit("        <inv:item sku=\"SKU-");
        emitInt(d);
        emitLit("-");
        emitInt(k);
        emitLit("-");
        emitInt(m);
        emitLit("\" taxable=\"");
        emitLit(taxable ? "true" : "false");
        emitLit("\" tax:category=\"");
        emitLit((m % 2 == 0) ? "standard" : "reduced");
        emitLit("\">\n");
        emitLit("          <inv:desc>Component #");
        emitInt(m + 1);
        emitLit(" &lt;v");
        emitInt(variant + 1);
        emitLit("&gt; &#64;spec</inv:desc>\n");
        emitLit("          <inv:price>");
        emitInt(price);
        emitLit(".");
        emitInt(<i32>((rng >> 24) % 100));
        emitLit("</inv:price>\n");
        emitLit("          <inv:qty>");
        emitInt(qty);
        emitLit("</inv:qty>\n");
        emitLit("          <tax:vat rate=\"");
        emitInt(vatPct);
        emitLit("\">");
        emitInt((price * qty * vatPct) / 100);
        emitLit("</tax:vat>\n");
        if (m == 0 && (k & 1) == 0) {
          emitLit("          <inv:note><![CDATA[raw <tag> & unescaped [spec]]]></inv:note>\n");
        }
        emitLit("        </inv:item>\n");
      }
      emitLit("      </inv:lines>\n");
      emitLit("    </inv:invoice>\n");
    }
    emitLit("  </department>\n");
  }

  emitLit("</catalog>\n");
  setXmlLen(wPos);
  return wPos;
}
