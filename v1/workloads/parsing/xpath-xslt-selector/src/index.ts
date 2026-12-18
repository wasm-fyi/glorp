// Entry point for xpath-xslt-selector (Wasm 1.0 MVP, AssemblyScript ReleaseSafe).
// Parses multi-namespace XML 1.0 documents with entity expansion, evaluates a full suite
// of XPath 1.0 axis/predicate/function AST queries, and runs XSLT-style template projection.
import "./abort";
import {
  TEXT_POOL,
  nodeCount,
  attrCount,
  xpathNsCount,
  resetAllArenas,
  nodeKind,
  nodeLocalOff,
  nodeLocalLen,
  nodeNsOff,
  nodeNsLen,
  fnv64Bytes,
  mix64,
} from "./arena";
import { parseXmlDocument, getParseErrors, getEntitiesExpanded } from "./xml_parser";
import { generateXmlCorpus } from "./corpus";
import { evalAndHashQuery, runXsltProjection } from "./xslt_engine";

export function benchmark(): u64 {
  let acc: u64 = 0x6a09e667f3bcc908;

  // Run 2 distinct document variants for rich multi-document coverage
  for (let variant: i32 = 0; variant < 2; variant++) {
    resetAllArenas();
    const docBytes = generateXmlCorpus(variant);
    const docId = parseXmlDocument();

    // Verify well-formedness & fold DOM structural metrics
    assert(getParseErrors() == 0);
    assert(nodeCount > 1000);
    assert(attrCount > 300);
    assert(xpathNsCount >= 3);
    assert(getEntitiesExpanded() > 200);
    acc = mix64(acc, <u64>docBytes);
    acc = mix64(acc, <u64>nodeCount);
    acc = mix64(acc, <u64>attrCount);
    acc = mix64(acc, <u64>xpathNsCount);
    acc = mix64(acc, <u64>getParseErrors());
    acc = mix64(acc, <u64>getEntitiesExpanded());

    // Hash every 7th node's resolved local-name & namespace URI
    for (let id: i32 = 1; id < nodeCount; id += 7) {
      acc = mix64(acc, <u64>nodeKind(id));
      acc = mix64(acc, fnv64Bytes(TEXT_POOL, nodeLocalOff(id), nodeLocalLen(id)));
      acc = mix64(acc, fnv64Bytes(TEXT_POOL, nodeNsOff(id), nodeNsLen(id)));
    }

    // Comprehensive XPath 1.0 query suite covering all axes, predicates, operators, and functions:
    // 1. Descendant + attribute equality + child comparison
    acc = evalAndHashQuery("//inv:invoice[@status='approved']/inv:lines/inv:item[inv:price > 75]", docId, acc);
    // 2. Ancestor axis traversal from deep leaf elements
    acc = evalAndHashQuery("//tax:vat[@rate >= 18]/ancestor::inv:invoice/@id", docId, acc);
    // 3. Ancestor-or-self + position predicate
    acc = evalAndHashQuery("//inv:item[position() = 1]/ancestor-or-self::*[position() <= 3]", docId, acc);
    // 4. Following-sibling axis with arithmetic predicate
    acc = evalAndHashQuery("//inv:item[inv:qty >= 6]/following-sibling::inv:item[inv:price < 80]", docId, acc);
    // 5. Preceding-sibling axis with last()
    acc = evalAndHashQuery("//inv:item[position() = last()]/preceding-sibling::inv:item[1]/@sku", docId, acc);
    // 6. Parent abbreviation '..' + boolean/not predicate
    acc = evalAndHashQuery("//meta:audit[@verified='true']/../inv:customer", docId, acc);
    // 7. Namespace wildcard prefix:* + attribute namespace resolution
    acc = evalAndHashQuery("//department[@tier='2']//tax:*[@rate > 12]", docId, acc);
    // 8. Namespaced attribute selection @tax:category
    acc = evalAndHashQuery("//inv:item[@tax:category='reduced' and @taxable='true']", docId, acc);
    // 9. Union operator '|' with document-order deduplication
    acc = evalAndHashQuery("//inv:invoice[@currency='EUR']/inv:customer | //department[1]/title", docId, acc);
    // 10. String functions: contains, starts-with, normalize-space, string-length
    acc = evalAndHashQuery("//inv:desc[contains(., 'v1') or starts-with(normalize-space(.), 'Component #2')]", docId, acc);
    // 11. Aggregate sum() and arithmetic expressions
    acc = evalAndHashQuery("sum(//inv:invoice[@status='settled']//inv:price) + count(//inv:item[@taxable='true']) * 10", docId, acc);
    // 12. Count with complex predicate using mod and div
    acc = evalAndHashQuery("count(//inv:item[(inv:qty mod 2) = 0 and (inv:price div inv:qty) >= 15])", docId, acc);
    // 13. Descendant axis explicit + text() node test
    acc = evalAndHashQuery("/catalog/department[2]/descendant::inv:note/text()", docId, acc);
    // 14. Comment and processing-instruction node tests
    acc = evalAndHashQuery("count(/comment() | /processing-instruction())", docId, acc);
    // 15. Name / local-name / namespace-uri functions
    acc = evalAndHashQuery("concat(local-name(//tax:vat[1]), '|', namespace-uri(//tax:vat[1]), '|', name(//inv:invoice[1]))", docId, acc);
    // 16. Substring & string-length on expanded entities
    acc = evalAndHashQuery("substring(//department[1]/title, 1, 18)", docId, acc);
    // 17. Floor / ceiling / round arithmetic
    acc = evalAndHashQuery("floor(sum(//inv:invoice[1]//inv:price)) + ceiling(sum(//inv:invoice[2]//tax:vat)) - round(12.6)", docId, acc);
    // 18. Preceding axis bounded inside department
    acc = evalAndHashQuery("count(//department[2]/inv:invoice[2]/preceding::inv:invoice[@status='approved'])", docId, acc);
    // 19. Following axis from first department
    acc = evalAndHashQuery("count(//department[1]/inv:invoice[1]/following::meta:audit[@priority >= 3])", docId, acc);
    // 20. Filter expression with chained predicates
    acc = evalAndHashQuery("(//inv:invoice[@status!='pending'])[position() >= 2 and position() <= 5]/@id", docId, acc);
    // 21. Not() and empty node-set boolean coercion
    acc = evalAndHashQuery("count(//inv:item[not(inv:note) and inv:qty > 3])", docId, acc);
    // 22. Self axis + descendant-or-self explicit
    acc = evalAndHashQuery("count(//department[3]/descendant-or-self::*[self::inv:item or self::tax:vat])", docId, acc);

    // XSLT-style template projection & XML summary generation
    acc = mix64(acc, runXsltProjection(docId));
  }

  return acc;
}
