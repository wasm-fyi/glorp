use alloc::string::String;
use alloc::vec::Vec;
use smallvec::SmallVec;

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Scheme {
    Http,
    Https,
}

#[derive(Clone, PartialEq, Eq, Debug)]
pub struct ParsedOrigin<'a> {
    pub scheme: Scheme,
    pub host: &'a str,
    pub port: u16,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum PortMatch {
    Exact(u16),
    Any,
}

#[derive(Clone, Copy, PartialEq, Eq, Debug)]
struct EndpointRule {
    scheme: Scheme,
    port: PortMatch,
}

struct TrieNode {
    label: String,
    children: Vec<TrieNode>,
    wildcard_child: bool,
    terminal_rules: SmallVec<[EndpointRule; 2]>,
    wildcard_rules: SmallVec<[EndpointRule; 2]>,
}

impl TrieNode {
    fn new(label: String) -> Self {
        Self {
            label,
            children: Vec::new(),
            wildcard_child: false,
            terminal_rules: SmallVec::new(),
            wildcard_rules: SmallVec::new(),
        }
    }
}

pub struct OriginAllowlistTrie {
    root: TrieNode,
    pub allow_any: bool,
}

pub fn parse_origin(raw: &str) -> Option<ParsedOrigin<'_>> {
    if raw.is_empty() || raw.eq_ignore_ascii_case("null") {
        return None;
    }
    let (scheme, rest, default_port) = if let Some(r) = raw.strip_prefix("https://") {
        (Scheme::Https, r, 443u16)
    } else if let Some(r) = raw.strip_prefix("http://") {
        (Scheme::Http, r, 80u16)
    } else {
        return None;
    };

    if rest.is_empty()
        || rest.contains('/')
        || rest.contains('?')
        || rest.contains('#')
        || rest.contains('@')
    {
        return None;
    }

    let (host, port) = if let Some(colon) = rest.rfind(':') {
        let h = &rest[..colon];
        let p_str = &rest[colon + 1..];
        if h.is_empty() || p_str.is_empty() {
            return None;
        }
        let port = parse_u16(p_str)?;
        if port == 0 {
            return None;
        }
        (h, port)
    } else {
        (rest, default_port)
    };

    if host.starts_with('.') || host.ends_with('.') || host.contains("..") {
        return None;
    }
    for b in host.bytes() {
        if !(b.is_ascii_alphanumeric() || b == b'-' || b == b'.') {
            return None;
        }
    }

    Some(ParsedOrigin { scheme, host, port })
}

fn parse_u16(s: &str) -> Option<u16> {
    let mut acc: u32 = 0;
    for b in s.bytes() {
        if !b.is_ascii_digit() {
            return None;
        }
        acc = acc * 10 + (b - b'0') as u32;
        if acc > 65535 {
            return None;
        }
    }
    Some(acc as u16)
}

fn split_reversed_labels(host: &str) -> SmallVec<[&str; 8]> {
    let mut labels: SmallVec<[&str; 8]> = SmallVec::new();
    for part in host.rsplit('.') {
        labels.push(part);
    }
    labels
}

fn lowercase_ascii(s: &str) -> String {
    let mut out = String::with_capacity(s.len());
    for b in s.bytes() {
        out.push(b.to_ascii_lowercase() as char);
    }
    out
}

impl OriginAllowlistTrie {
    pub fn new(allow_any: bool) -> Self {
        Self {
            root: TrieNode::new(String::new()),
            allow_any,
        }
    }

    /// Inserts patterns like:
    /// - "https://app.example.com"
    /// - "https://app.example.com:8443"
    /// - "https://*.cdn.example.com"
    /// - "http://localhost:*"
    pub fn add_pattern(&mut self, pattern: &str) -> bool {
        if pattern == "*" {
            self.allow_any = true;
            return true;
        }
        let (scheme, rest, default_port) = if let Some(r) = pattern.strip_prefix("https://") {
            (Scheme::Https, r, 443u16)
        } else if let Some(r) = pattern.strip_prefix("http://") {
            (Scheme::Http, r, 80u16)
        } else {
            return false;
        };

        let (host_pat, port_match) = if let Some(colon) = rest.rfind(':') {
            let h = &rest[..colon];
            let p = &rest[colon + 1..];
            if p == "*" {
                (h, PortMatch::Any)
            } else if let Some(num) = parse_u16(p) {
                (h, PortMatch::Exact(num))
            } else {
                return false;
            }
        } else {
            (rest, PortMatch::Exact(default_port))
        };

        let (is_wildcard, base_host) = if let Some(stripped) = host_pat.strip_prefix("*.") {
            (true, stripped)
        } else {
            (false, host_pat)
        };

        if base_host.is_empty() {
            return false;
        }

        let labels = split_reversed_labels(base_host);
        let mut node = &mut self.root;
        for lbl in labels {
            let low = lowercase_ascii(lbl);
            let pos = node.children.iter().position(|c| c.label == low);
            let idx = match pos {
                Some(i) => i,
                None => {
                    node.children.push(TrieNode::new(low));
                    node.children.len() - 1
                }
            };
            node = &mut node.children[idx];
        }

        let rule = EndpointRule {
            scheme,
            port: port_match,
        };
        if is_wildcard {
            node.wildcard_child = true;
            node.wildcard_rules.push(rule);
        } else {
            node.terminal_rules.push(rule);
        }
        true
    }

    pub fn matches(&self, origin: &ParsedOrigin<'_>) -> bool {
        if self.allow_any {
            return true;
        }
        let labels = split_reversed_labels(origin.host);
        let mut node = &self.root;
        for (depth, lbl) in labels.iter().enumerate() {
            // If a wildcard rule sits at this parent and there is at least one remaining label,
            // it matches any subdomain suffix beneath this parent.
            if node.wildcard_child && depth > 0 {
                if rules_match(&node.wildcard_rules, origin) {
                    return true;
                }
            }
            let mut found = None;
            for (i, child) in node.children.iter().enumerate() {
                if child.label.eq_ignore_ascii_case(lbl) {
                    found = Some(i);
                    break;
                }
            }
            match found {
                Some(idx) => node = &node.children[idx],
                None => return false,
            }
        }
        rules_match(&node.terminal_rules, origin)
    }
}

fn rules_match(rules: &[EndpointRule], origin: &ParsedOrigin<'_>) -> bool {
    for r in rules {
        if r.scheme == origin.scheme {
            match r.port {
                PortMatch::Any => return true,
                PortMatch::Exact(p) if p == origin.port => return true,
                _ => {}
            }
        }
    }
    false
}
