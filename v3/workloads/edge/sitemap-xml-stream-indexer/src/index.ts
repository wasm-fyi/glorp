import { abort } from "./abort";
import {
  FNV64_OFFSET,
  FNV64_PRIME,
  canonicalizeUrl,
  fnv32Bytes,
  fnv64Byte,
  fnv64Bytes,
  parseLastmodIso,
  unescapeXmlEntities,
} from "./canonicalizer";
import { CORPUS_PTR, buildXmlCorpus } from "./corpus";

@external("env", "sax_reset")
declare function saxReset(stackPtr: usize): void;

@external("env", "sax_push_tag")
declare function saxPushTag(stackPtr: usize, tagHash: u32, nsId: i32): i32;

@external("env", "sax_pop_tag")
declare function saxPopTag(stackPtr: usize, tagHash: u32, nsId: i32): i32;

@external("env", "sax_validate_url")
declare function saxValidateUrl(ptr: usize, len: i32): i32;

@external("env", "sax_get_stat")
declare function saxGetStat(which: i32): i32;

// Static scratch buffers (zero dynamic heap allocation)
const STACK_PTR: usize = memory.data(512);
const TOKEN_CAP: i32 = 2048;
const TOKEN_PTR: usize = memory.data(2048);
const ATTR_NAME_PTR: usize = memory.data(256);
const ATTR_VAL_PTR: usize = memory.data(2048);
const UNESC_PTR: usize = memory.data(2048);
const CANON_PTR: usize = memory.data(2048);
const TMP_PATH_PTR: usize = memory.data(2048);

// Precomputed FNV-32 tag hashes for local names
const TAG_LOC: u32 = 0x5c36c077;       // computed dynamically at init for exactness
let H_LOC: u32 = 0;
let H_LASTMOD: u32 = 0;
let H_UPDATED: u32 = 0;
let H_LINK: u32 = 0;
let H_URLSET: u32 = 0;
let H_SITEMAPINDEX: u32 = 0;
let H_FEED: u32 = 0;
let H_ENTRY: u32 = 0;
let H_URL: u32 = 0;
let H_SITEMAP: u32 = 0;

function hashAscii(s: string): u32 {
  let h: u32 = 2166136261;
  for (let i = 0; i < s.length; i++) {
    h = (h ^ <u32>s.charCodeAt(i)) * 16777619;
  }
  return h;
}

function initHashes(): void {
  if (H_LOC != 0) return;
  H_LOC = hashAscii("loc");
  H_LASTMOD = hashAscii("lastmod");
  H_UPDATED = hashAscii("updated");
  H_LINK = hashAscii("link");
  H_URLSET = hashAscii("urlset");
  H_SITEMAPINDEX = hashAscii("sitemapindex");
  H_FEED = hashAscii("feed");
  H_ENTRY = hashAscii("entry");
  H_URL = hashAscii("url");
  H_SITEMAP = hashAscii("sitemap");
}

// SAX scanner states
const ST_TEXT: i32 = 0;
const ST_LT: i32 = 1;
const ST_TAG_OPEN_NAME: i32 = 2;
const ST_TAG_CLOSE_NAME: i32 = 3;
const ST_TAG_WS: i32 = 4;
const ST_ATTR_NAME: i32 = 5;
const ST_ATTR_EQ: i32 = 6;
const ST_ATTR_VAL_WAIT: i32 = 7;
const ST_ATTR_VAL: i32 = 8;
const ST_COMMENT_1: i32 = 9;
const ST_COMMENT_2: i32 = 10;
const ST_COMMENT_BODY: i32 = 11;
const ST_COMMENT_END1: i32 = 12;
const ST_COMMENT_END2: i32 = 13;
const ST_PI: i32 = 14;
const ST_PI_Q: i32 = 15;
const ST_BANG: i32 = 16;
const ST_CDATA_HEAD: i32 = 17;
const ST_CDATA_BODY: i32 = 18;
const ST_CDATA_END1: i32 = 19;
const ST_CDATA_END2: i32 = 20;

const NS_DEFAULT: i32 = 1;
const NS_XHTML: i32 = 2;
const NS_ATOM: i32 = 3;

class SaxIndexer {
  state: i32 = ST_TEXT;
  tokLen: i32 = 0;
  attrNameLen: i32 = 0;
  attrValLen: i32 = 0;
  attrQuote: u8 = 0x22;
  selfClosing: bool = false;
  curTagHash: u32 = 0;
  curTagNs: i32 = NS_DEFAULT;
  captureTextKind: i32 = 0; // 1=loc, 2=lastmod/updated
  inAtom: bool = false;

  // Attribute snapshot for <xhtml:link> / <link>
  linkRelHash: u32 = 0;
  linkHreflangHash: u32 = 0;
  linkHrefLen: i32 = 0;

  // Counters and digest
  digest: u64 = FNV64_OFFSET;
  validUrls: u32 = 0;
  validDates: u32 = 0;
  altLinks: u32 = 0;
  atomEntries: u32 = 0;
  tagsProcessed: u32 = 0;

  reset(): void {
    this.state = ST_TEXT;
    this.tokLen = 0;
    this.attrNameLen = 0;
    this.attrValLen = 0;
    this.attrQuote = 0x22;
    this.selfClosing = false;
    this.curTagHash = 0;
    this.curTagNs = NS_DEFAULT;
    this.captureTextKind = 0;
    this.inAtom = false;
    this.linkRelHash = 0;
    this.linkHreflangHash = 0;
    this.linkHrefLen = 0;
    this.digest = FNV64_OFFSET;
    this.validUrls = 0;
    this.validDates = 0;
    this.altLinks = 0;
    this.atomEntries = 0;
    this.tagsProcessed = 0;
    saxReset(STACK_PTR);
  }

  private resolveTag(ptr: usize, len: i32): void {
    // Split prefix:localname if ':' present
    let colon = -1;
    for (let i = 0; i < len; i++) {
      if (load<u8>(ptr + <usize>i) == 0x3a) {
        colon = i;
        break;
      }
    }
    if (colon > 0) {
      // Check xhtml prefix
      let ns = NS_DEFAULT;
      if (
        colon == 5 &&
        load<u8>(ptr) == 0x78 &&
        load<u8>(ptr + 1) == 0x68 &&
        load<u8>(ptr + 2) == 0x74 &&
        load<u8>(ptr + 3) == 0x6d &&
        load<u8>(ptr + 4) == 0x6c
      ) {
        ns = NS_XHTML;
      } else {
        ns = <i32>fnv32Bytes(ptr, colon);
      }
      this.curTagNs = ns;
      this.curTagHash = fnv32Bytes(ptr + <usize>(colon + 1), len - (colon + 1));
    } else {
      this.curTagHash = fnv32Bytes(ptr, len);
      if (this.curTagHash == H_FEED) this.inAtom = true;
      else if (this.curTagHash == H_URLSET || this.curTagHash == H_SITEMAPINDEX) this.inAtom = false;
      this.curTagNs = this.inAtom ? NS_ATOM : NS_DEFAULT;
    }
  }

  private processUrlBuffer(rawPtr: usize, rawLen: i32, isAlternate: bool): void {
    const decLen = unescapeXmlEntities(rawPtr, rawLen, UNESC_PTR, TOKEN_CAP);
    const valid = saxValidateUrl(UNESC_PTR, decLen);
    if (valid > 0) {
      const canonLen = canonicalizeUrl(UNESC_PTR, decLen, CANON_PTR, TMP_PATH_PTR, TOKEN_CAP);
      if (canonLen > 0) {
        this.digest = fnv64Bytes(this.digest, CANON_PTR, canonLen);
        this.digest = fnv64Byte(this.digest, isAlternate ? 0x41 : 0x4c);
        if (isAlternate) {
          this.altLinks++;
          this.digest ^= <u64>this.linkRelHash * 0x9e3779b97f4a7c15;
          this.digest ^= <u64>this.linkHreflangHash * 0xbf58476d1ce4e5b9;
        } else {
          this.validUrls++;
        }
      }
    } else {
      this.digest = fnv64Byte(this.digest, <u8>(-valid));
    }
  }

  private finishStartTag(): void {
    this.tagsProcessed++;
    if (this.curTagHash == H_ENTRY) {
      this.atomEntries++;
    }
    if (!this.selfClosing) {
      saxPushTag(STACK_PTR, this.curTagHash, this.curTagNs);
      if (this.curTagHash == H_LOC) {
        this.captureTextKind = 1;
      } else if (this.curTagHash == H_LASTMOD || this.curTagHash == H_UPDATED) {
        this.captureTextKind = 2;
      } else {
        this.captureTextKind = 0;
      }
    } else {
      this.captureTextKind = 0;
    }
    if (this.curTagHash == H_LINK && this.linkHrefLen > 0) {
      this.processUrlBuffer(TMP_PATH_PTR, this.linkHrefLen, true);
    }
    this.linkRelHash = 0;
    this.linkHreflangHash = 0;
    this.linkHrefLen = 0;
    this.tokLen = 0;
    this.selfClosing = false;
  }

  private commitAttribute(): void {
    if (this.attrNameLen == 4 &&
        load<u8>(ATTR_NAME_PTR) == 0x68 &&
        load<u8>(ATTR_NAME_PTR + 1) == 0x72 &&
        load<u8>(ATTR_NAME_PTR + 2) == 0x65 &&
        load<u8>(ATTR_NAME_PTR + 3) == 0x66) {
      const cpy = min(this.attrValLen, TOKEN_CAP);
      memory.copy(TMP_PATH_PTR, ATTR_VAL_PTR, <usize>cpy);
      this.linkHrefLen = cpy;
    } else if (this.attrNameLen == 3 &&
        load<u8>(ATTR_NAME_PTR) == 0x72 &&
        load<u8>(ATTR_NAME_PTR + 1) == 0x65 &&
        load<u8>(ATTR_NAME_PTR + 2) == 0x6c) {
      this.linkRelHash = fnv32Bytes(ATTR_VAL_PTR, this.attrValLen);
    } else if (this.attrNameLen == 8 &&
        load<u8>(ATTR_NAME_PTR) == 0x68 &&
        load<u8>(ATTR_NAME_PTR + 4) == 0x6c &&
        load<u8>(ATTR_NAME_PTR + 7) == 0x67) {
      this.linkHreflangHash = fnv32Bytes(ATTR_VAL_PTR, this.attrValLen);
    }
  }

  private commitText(): void {
    if (this.captureTextKind == 1 && this.tokLen > 0) {
      this.processUrlBuffer(TOKEN_PTR, this.tokLen, false);
    } else if (this.captureTextKind == 2 && this.tokLen > 0) {
      const packed = parseLastmodIso(TOKEN_PTR, this.tokLen);
      if (packed != 0) {
        this.validDates++;
        this.digest = (this.digest ^ <u64>packed) * FNV64_PRIME;
      }
    }
    this.tokLen = 0;
    this.captureTextKind = 0;
  }

  feedChunk(chunkPtr: usize, chunkLen: i32): void {
    for (let i = 0; i < chunkLen; i++) {
      const c = load<u8>(chunkPtr + <usize>i);
      const st = this.state;

      if (st == ST_TEXT) {
        if (c == 0x3c) { // '<'
          this.commitText();
          this.state = ST_LT;
        } else if (this.captureTextKind != 0 && this.tokLen < TOKEN_CAP) {
          store<u8>(TOKEN_PTR + <usize>this.tokLen, c);
          this.tokLen++;
        }
      } else if (st == ST_LT) {
        if (c == 0x2f) { // '/'
          this.tokLen = 0;
          this.state = ST_TAG_CLOSE_NAME;
        } else if (c == 0x3f) { // '?'
          this.state = ST_PI;
        } else if (c == 0x21) { // '!'
          this.tokLen = 0;
          this.state = ST_BANG;
        } else if (c > 0x20) {
          store<u8>(TOKEN_PTR, c);
          this.tokLen = 1;
          this.selfClosing = false;
          this.linkRelHash = 0;
          this.linkHreflangHash = 0;
          this.linkHrefLen = 0;
          this.state = ST_TAG_OPEN_NAME;
        }
      } else if (st == ST_TAG_OPEN_NAME) {
        if (c == 0x3e) { // '>'
          this.resolveTag(TOKEN_PTR, this.tokLen);
          this.finishStartTag();
          this.state = ST_TEXT;
        } else if (c == 0x2f) { // '/'
          this.resolveTag(TOKEN_PTR, this.tokLen);
          this.selfClosing = true;
          this.state = ST_TAG_WS;
        } else if (c <= 0x20) {
          this.resolveTag(TOKEN_PTR, this.tokLen);
          this.state = ST_TAG_WS;
        } else if (this.tokLen < TOKEN_CAP) {
          store<u8>(TOKEN_PTR + <usize>this.tokLen, c);
          this.tokLen++;
        }
      } else if (st == ST_TAG_CLOSE_NAME) {
        if (c == 0x3e) {
          this.resolveTag(TOKEN_PTR, this.tokLen);
          saxPopTag(STACK_PTR, this.curTagHash, this.curTagNs);
          this.tagsProcessed++;
          this.tokLen = 0;
          this.state = ST_TEXT;
        } else if (c > 0x20 && this.tokLen < TOKEN_CAP) {
          store<u8>(TOKEN_PTR + <usize>this.tokLen, c);
          this.tokLen++;
        }
      } else if (st == ST_TAG_WS) {
        if (c == 0x3e) {
          this.finishStartTag();
          this.state = ST_TEXT;
        } else if (c == 0x2f) {
          this.selfClosing = true;
        } else if (c > 0x20) {
          store<u8>(ATTR_NAME_PTR, c);
          this.attrNameLen = 1;
          this.state = ST_ATTR_NAME;
        }
      } else if (st == ST_ATTR_NAME) {
        if (c == 0x3d) { // '='
          this.state = ST_ATTR_VAL_WAIT;
        } else if (c <= 0x20) {
          this.state = ST_ATTR_EQ;
        } else if (c == 0x3e) {
          this.finishStartTag();
          this.state = ST_TEXT;
        } else if (this.attrNameLen < 255) {
          store<u8>(ATTR_NAME_PTR + <usize>this.attrNameLen, c);
          this.attrNameLen++;
        }
      } else if (st == ST_ATTR_EQ) {
        if (c == 0x3d) {
          this.state = ST_ATTR_VAL_WAIT;
        } else if (c == 0x3e) {
          this.finishStartTag();
          this.state = ST_TEXT;
        }
      } else if (st == ST_ATTR_VAL_WAIT) {
        if (c == 0x22 || c == 0x27) {
          this.attrQuote = c;
          this.attrValLen = 0;
          this.state = ST_ATTR_VAL;
        }
      } else if (st == ST_ATTR_VAL) {
        if (c == this.attrQuote) {
          this.commitAttribute();
          this.state = ST_TAG_WS;
        } else if (this.attrValLen < TOKEN_CAP) {
          store<u8>(ATTR_VAL_PTR + <usize>this.attrValLen, c);
          this.attrValLen++;
        }
      } else if (st == ST_PI) {
        if (c == 0x3f) this.state = ST_PI_Q;
      } else if (st == ST_PI_Q) {
        if (c == 0x3e) this.state = ST_TEXT;
        else if (c != 0x3f) this.state = ST_PI;
      } else if (st == ST_BANG) {
        if (c == 0x2d) {
          this.state = ST_COMMENT_1;
        } else if (c == 0x5b) { // '['
          this.tokLen = 0;
          this.state = ST_CDATA_HEAD;
        } else if (c == 0x3e) {
          this.state = ST_TEXT;
        }
      } else if (st == ST_COMMENT_1) {
        if (c == 0x2d) this.state = ST_COMMENT_BODY;
        else this.state = ST_TEXT;
      } else if (st == ST_COMMENT_BODY) {
        if (c == 0x2d) this.state = ST_COMMENT_END1;
      } else if (st == ST_COMMENT_END1) {
        if (c == 0x2d) this.state = ST_COMMENT_END2;
        else this.state = ST_COMMENT_BODY;
      } else if (st == ST_COMMENT_END2) {
        if (c == 0x3e) this.state = ST_TEXT;
        else if (c != 0x2d) this.state = ST_COMMENT_BODY;
      } else if (st == ST_CDATA_HEAD) {
        if (c == 0x5b && this.tokLen >= 5) { // "CDATA["
          this.state = ST_CDATA_BODY;
        } else {
          this.tokLen++;
        }
      } else if (st == ST_CDATA_BODY) {
        if (c == 0x5d) this.state = ST_CDATA_END1;
      } else if (st == ST_CDATA_END1) {
        if (c == 0x5d) this.state = ST_CDATA_END2;
        else this.state = ST_CDATA_BODY;
      } else if (st == ST_CDATA_END2) {
        if (c == 0x3e) this.state = ST_TEXT;
        else if (c != 0x5d) this.state = ST_CDATA_BODY;
      }
    }
  }
}

const INDEXER = new SaxIndexer();
const CHUNK_BUF_PTR: usize = memory.data(256);

export function benchmark(): u64 {
  initHashes();
  INDEXER.reset();

  const totalLen = buildXmlCorpus();
  const chunkSize: i32 = 128;
  let offset: i32 = 0;
  while (offset < totalLen) {
    const n = min(chunkSize, totalLen - offset);
    // Bulk-memory copy into streaming chunk window
    memory.copy(CHUNK_BUF_PTR, CORPUS_PTR + <usize>offset, <usize>n);
    INDEXER.feedChunk(CHUNK_BUF_PTR, n);
    offset += n;
  }

  let out = INDEXER.digest;
  out ^= (<u64>INDEXER.validUrls) << 32;
  out ^= (<u64>INDEXER.validDates) << 16;
  out ^= (<u64>INDEXER.altLinks) << 8;
  out ^= <u64>INDEXER.atomEntries;
  out = (out ^ <u64>INDEXER.tagsProcessed) * FNV64_PRIME;
  out = (out ^ <u64>saxGetStat(1)) * FNV64_PRIME; // max depth
  out = (out ^ <u64>saxGetStat(2)) * FNV64_PRIME; // xml exceptions caught
  out = (out ^ <u64>saxGetStat(3)) * FNV64_PRIME; // url exceptions caught
  return out;
}
