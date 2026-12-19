use crate::lexer::{ArgToken, InterpPart};
use crate::parser::{BlockKind, LocationModifier, NginxArena};
use regex_lite::Regex;
use rustc_hash::FxHashMap;
use xxhash_rust::xxh64::xxh64;

struct CompiledLocation {
    block_id: usize,
    modifier: LocationModifier,
    pattern: String,
    regex: Option<Regex>,
    proxy_pass: Option<String>,
    header_vals: Vec<String>,
}

struct ServerEntry {
    server_names: Vec<String>,
    locations: Vec<CompiledLocation>,
}

pub struct NginxRouter {
    upstreams: FxHashMap<String, Vec<String>>,
    servers: Vec<ServerEntry>,
}

fn expand_arg(arg: &ArgToken, vars: &FxHashMap<&str, &str>) -> String {
    let mut out = String::new();
    for p in &arg.parts {
        match p {
            InterpPart::Lit(s) => out.push_str(s),
            InterpPart::Var(v) => {
                if let Some(val) = vars.get(v.as_str()) {
                    out.push_str(val);
                } else {
                    out.push('$');
                    out.push_str(v);
                }
            }
        }
    }
    out
}

impl NginxRouter {
    pub fn from_arena(arena: &NginxArena) -> Self {
        let mut upstreams: FxHashMap<String, Vec<String>> = FxHashMap::default();
        let mut servers: Vec<ServerEntry> = Vec::new();

        for blk in &arena.blocks {
            if blk.kind == BlockKind::Upstream && !blk.header_args.is_empty() {
                let uname = blk.header_args[0].raw.clone();
                let mut peers = Vec::new();
                for d in &blk.directives {
                    if d.name == "server" && !d.args.is_empty() {
                        peers.push(d.args[0].raw.clone());
                    }
                }
                upstreams.insert(uname, peers);
            } else if blk.kind == BlockKind::Server {
                let mut names = Vec::new();
                let mut locs = Vec::new();
                for d in &blk.directives {
                    if d.name == "server_name" {
                        for a in &d.args {
                            names.push(a.raw.clone());
                        }
                    } else if d.name == "location" {
                        if let Some(cid) = d.child_block {
                            let cblk = &arena.blocks[cid];
                            let modifier = cblk.loc_mod.unwrap_or(LocationModifier::Prefix);
                            let pat = cblk
                                .header_args
                                .first()
                                .map(|a| a.raw.clone())
                                .unwrap_or_default();
                            let regex = match modifier {
                                LocationModifier::Regex => Regex::new(&pat).ok(),
                                LocationModifier::RegexCaseInsens => {
                                    let ci = format!("(?i){}", pat);
                                    Regex::new(&ci).ok()
                                }
                                _ => None,
                            };
                            let mut proxy_pass = None;
                            let mut header_vals = Vec::new();
                            for ld in &cblk.directives {
                                if ld.name == "proxy_pass" && !ld.args.is_empty() {
                                    proxy_pass = Some(ld.args[0].raw.clone());
                                } else if ld.name == "add_header" || ld.name == "proxy_set_header" {
                                    for a in &ld.args {
                                        header_vals.push(a.raw.clone());
                                    }
                                }
                            }
                            locs.push(CompiledLocation {
                                block_id: cid,
                                modifier,
                                pattern: pat,
                                regex,
                                proxy_pass,
                                header_vals,
                            });
                        }
                    }
                }
                servers.push(ServerEntry {
                    server_names: names,
                    locations: locs,
                });
            }
        }
        Self { upstreams, servers }
    }

    pub fn route_request(&self, host: &str, uri: &str, vars: &FxHashMap<&str, &str>, seed: u64) -> u64 {
        let srv = self
            .servers
            .iter()
            .find(|s| s.server_names.iter().any(|n| n == host))
            .or_else(|| self.servers.first());

        let Some(srv) = srv else { return seed };

        // 1. Exact (=)
        if let Some(loc) = srv
            .locations
            .iter()
            .find(|l| l.modifier == LocationModifier::Exact && l.pattern == uri)
        {
            return self.hash_matched(loc, vars, seed);
        }

        // 2. Longest prefix (Prefix or PreferentialPrefix ^~)
        let mut best_prefix: Option<&CompiledLocation> = None;
        let mut best_len = 0usize;
        for loc in &srv.locations {
            if matches!(
                loc.modifier,
                LocationModifier::Prefix | LocationModifier::PreferentialPrefix
            ) && uri.starts_with(&loc.pattern)
                && loc.pattern.len() >= best_len
            {
                best_len = loc.pattern.len();
                best_prefix = Some(loc);
            }
        }

        if let Some(bp) = best_prefix {
            if bp.modifier == LocationModifier::PreferentialPrefix {
                return self.hash_matched(bp, vars, seed);
            }
        }

        // 3. First matching regex (~ or ~*) in declaration order
        for loc in &srv.locations {
            if let Some(re) = &loc.regex {
                if re.is_match(uri) {
                    return self.hash_matched(loc, vars, seed);
                }
            }
        }

        // 4. Fallback to longest prefix
        if let Some(bp) = best_prefix {
            return self.hash_matched(bp, vars, seed);
        }
        seed
    }

    fn hash_matched(&self, loc: &CompiledLocation, vars: &FxHashMap<&str, &str>, seed: u64) -> u64 {
        let mut h = xxh64(&loc.block_id.to_le_bytes(), seed);
        h = xxh64(loc.pattern.as_bytes(), h);
        if let Some(pp) = &loc.proxy_pass {
            let trimmed = pp.strip_prefix("http://").unwrap_or(pp);
            let uname = trimmed.split('/').next().unwrap_or(trimmed);
            if let Some(peers) = self.upstreams.get(uname) {
                for p in peers {
                    h = xxh64(p.as_bytes(), h);
                }
            }
            h = xxh64(pp.as_bytes(), h);
        }
        for hv in &loc.header_vals {
            let arg = crate::lexer::ArgToken {
                raw: hv.clone(),
                quote: crate::lexer::ArgQuote::Double,
                parts: smallvec::smallvec![InterpPart::Lit(hv.clone())],
            };
            let exp = expand_arg(&arg, vars);
            h = xxh64(exp.as_bytes(), h);
        }
        h
    }
}
