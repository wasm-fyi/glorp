module main;

import dom;
import corpus;

dom::XmlDoc g_doc;
char[16384] g_big_xml;

fn ulong fnv1a64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong hash_slice(ulong h, dom::Slice s) {
    h = fnv1a64(h, s.len);
    for (uint i = 0; i < s.len; i++) {
        h = fnv1a64(h, (ulong)s.ptr[i]);
    }
    return h;
}

fn ulong hash_dom(dom::XmlDoc* doc) {
    ulong h = 0xcbf29ce484222325;
    h = fnv1a64(h, doc.num_nodes);
    h = fnv1a64(h, doc.num_attrs);
    h = fnv1a64(h, doc.entity_decodes);
    h = fnv1a64(h, doc.zero_copy_slices);
    for (uint i = 0; i < doc.num_nodes; i++) {
        dom::XmlNode* n = &doc.nodes[i];
        h = fnv1a64(h, (ulong)n.kind);
        h = hash_slice(h, n.name);
        h = hash_slice(h, n.text);
        h = fnv1a64(h, n.attr_count);
        for (uint a = 0; a < n.attr_count; a++) {
            dom::XmlAttr* at = &doc.attrs[n.first_attr + a];
            h = hash_slice(h, at.name);
            h = hash_slice(h, at.value);
        }
    }
    return h;
}

fn int find_child(dom::XmlDoc* doc, int parent, char* tag, uint tag_len) {
    int c = doc.nodes[parent].first_child;
    while (c >= 0) {
        if (doc.nodes[c].kind == dom::NODE_ELEMENT && dom::slice_eq_str(doc.nodes[c].name, tag, tag_len)) {
            return c;
        }
        c = doc.nodes[c].next_sibling;
    }
    return -1;
}

fn ulong verify_kat() {
    // 1. Parse POM XML and verify entity decoding + CDATA + PI + Comment
    if (!dom::parse_xml(&g_doc, corpus::XML_POM.ptr, corpus::XML_POM.len)) {
        return 0xDEAD0001;
    }
    if (g_doc.root_elem < 0 || g_doc.entity_decodes < 4) return 0xDEAD0002;
    int desc = find_child(&g_doc, g_doc.root_elem, "description", 11);
    if (desc < 0) return 0xDEAD0003;
    int txt = g_doc.nodes[desc].first_child;
    if (txt < 0 || g_doc.nodes[txt].kind != dom::NODE_TEXT) return 0xDEAD0004;
    // "Fast & compact zero-copy XML <tag> parser ★" -> contains '&' and '<tag>'
    bool saw_lt = false;
    for (uint i = 0; i < g_doc.nodes[txt].text.len; i++) {
        if (g_doc.nodes[txt].text.ptr[i] == '<') saw_lt = true;
    }
    if (!saw_lt) return 0xDEAD0005;

    // 2. Parse RSS decimal entities &#65;&#66;&#67; -> "ABC"
    if (!dom::parse_xml(&g_doc, corpus::XML_RSS.ptr, corpus::XML_RSS.len)) {
        return 0xDEAD0006;
    }
    if (g_doc.entity_decodes < 8) return 0xDEAD0007;

    // 3. Mismatched closing tag must fail cleanly
    if (dom::parse_xml(&g_doc, corpus::XML_MALFORMED.ptr, corpus::XML_MALFORMED.len)) {
        return 0xDEAD0008;
    }

    return 0;
}

fn uint build_large_xml_feed() {
    char* dst = &g_big_xml[0];
    uint pos = 0;
    char[] hdr = "<feed version=\"2.0\" source=\"glorp\">";
    dom::xml_bulk_copy(dst + pos, hdr.ptr, hdr.len);
    pos += hdr.len;

    char[] item_a = "<entry id=\"1\" status=\"ok\"><title>Item &amp; Alpha</title><val>100</val></entry>";
    char[] item_b = "<entry id=\"2\" status=\"warn\"><title>Beta &lt;2&gt;</title><val>250</val></entry>";
    for (uint i = 0; i < 40; i++) {
        if ((i & 1) == 0) {
            dom::xml_bulk_copy(dst + pos, item_a.ptr, item_a.len);
            pos += item_a.len;
        } else {
            dom::xml_bulk_copy(dst + pos, item_b.ptr, item_b.len);
            pos += item_b.len;
        }
    }
    char[] ftr = "</feed>";
    dom::xml_bulk_copy(dst + pos, ftr.ptr, ftr.len);
    pos += ftr.len;
    return pos;
}

fn ulong benchmark() @export("benchmark") {
    ulong err = verify_kat();
    if (err != 0) return err;

    ulong h = 0xcbf29ce484222325;
    for (uint round = 0; round < 8; round++) {
        if (!dom::parse_xml(&g_doc, corpus::XML_POM.ptr, corpus::XML_POM.len)) return 0xDEAD0010;
        h = fnv1a64(h, hash_dom(&g_doc));

        if (!dom::parse_xml(&g_doc, corpus::XML_SVG.ptr, corpus::XML_SVG.len)) return 0xDEAD0011;
        h = fnv1a64(h, hash_dom(&g_doc));

        if (!dom::parse_xml(&g_doc, corpus::XML_RSS.ptr, corpus::XML_RSS.len)) return 0xDEAD0012;
        h = fnv1a64(h, hash_dom(&g_doc));

        uint big_len = build_large_xml_feed();
        if (!dom::parse_xml(&g_doc, &g_big_xml[0], big_len)) return 0xDEAD0013;
        h = fnv1a64(h, hash_dom(&g_doc));
    }
    return h;
}
