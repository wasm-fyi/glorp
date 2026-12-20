mod lexer;
mod parser;
mod router;

use lexer::lex_nginx;
use parser::parse_nginx_tokens;
use router::NginxRouter;
use rustc_hash::FxHashMap;
use xxhash_rust::xxh64::xxh64;

const NGINX_BASE_CONF: &str = r#"
worker_processes auto;
error_log /var/log/nginx/error.log warn;

events {
    worker_connections 4096;
    multi_accept on;
}

http {
    include /etc/nginx/mime.types;
    default_type application/octet-stream;

    map $http_upgrade $connection_upgrade {
        default upgrade;
        ''      close;
    }

    upstream auth_backend {
        least_conn;
        server 10.0.1.10:8080 weight=3;
        server 10.0.1.11:8080 backup;
    }

    upstream static_cdn {
        server 10.0.2.20:9000;
        server 10.0.2.21:9000;
    }

    server {
        listen 443 ssl http2;
        server_name api.glorp.internal;

        location = /healthz {
            add_header X-Probe "exact-$host";
            return 200 "ok";
        }

        location ^~ /static/ {
            proxy_pass http://static_cdn;
            add_header Cache-Control 'public, max-age=31536000';
        }

        location ~* \.(png|jpg|webp|svg|woff2)$ {
            proxy_pass http://static_cdn;
            add_header X-Asset "media-${uri}";
        }

        location ~ ^/api/v[0-9]+/tokens/.*$ {
            proxy_pass http://auth_backend;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-Proto $scheme;
        }

        location /api/ {
            proxy_pass http://auth_backend;
            proxy_set_header Host $host;
        }
    }

    server {
        listen 80;
        server_name edge.glorp.internal;

        location / {
            if ($scheme = "http") {
                return 301 "https://$host$request_uri";
            }
            proxy_pass http://auth_backend;
        }
    }
}
"#;

fn build_procedural_conf(seed: usize) -> String {
    let mut s = String::from("events { worker_connections 1024; }\nhttp {\n");
    s.push_str("  upstream svc_pool {\n");
    for i in 0..4 {
        s.push_str(&format!("    server 10.1.{}.{}:8080;\n", seed & 15, 10 + i));
    }
    s.push_str("  }\n  server {\n    server_name svc.internal;\n");
    for i in 0..8 {
        if i % 3 == 0 {
            s.push_str(&format!(
                "    location ~* ^/v{}/items/[0-9]+\\.(json|pb)$ {{\n      proxy_pass http://svc_pool;\n      proxy_set_header X-Req \"${{request_uri}}-v{}\";\n    }}\n",
                i + (seed & 3),
                i
            ));
        } else {
            s.push_str(&format!(
                "    location /route_{}/ {{\n      proxy_pass http://svc_pool;\n      add_header X-Route 'r{}';\n    }}\n",
                i + (seed & 7),
                i
            ));
        }
    }
    s.push_str("  }\n}\n");
    s
}

fn hash_arena(arena: &parser::NginxArena, seed: u64) -> u64 {
    let mut h = xxh64(&arena.blocks.len().to_le_bytes(), seed);
    h = xxh64(&arena.total_directives.to_le_bytes(), h);
    h = xxh64(&arena.total_interpolations.to_le_bytes(), h);
    for blk in &arena.blocks {
        let k = blk.kind as u8;
        h = xxh64(&[k], h);
        h = xxh64(&blk.id.to_le_bytes(), h);
        if let Some(pid) = blk.parent {
            h = xxh64(&pid.to_le_bytes(), h);
        }
        for d in &blk.directives {
            h = xxh64(d.name.as_bytes(), h);
            if let Some(lm) = d.loc_mod {
                h = xxh64(&[lm as u8], h);
            }
            for a in &d.args {
                h = xxh64(&[a.quote as u8], h);
                h = xxh64(a.raw.as_bytes(), h);
            }
        }
    }
    h
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut h = 0x9E37_79B9_7F4A_7C15u64;

    let mut vars: FxHashMap<&str, &str> = FxHashMap::default();
    vars.insert("host", "api.glorp.internal");
    vars.insert("scheme", "https");
    vars.insert("remote_addr", "192.0.2.44");
    vars.insert("request_uri", "/api/v2/tokens/issue");
    vars.insert("uri", "/assets/logo.WEBP");

    let uris = [
        "/healthz",
        "/static/app.js",
        "/media/banner.WEBP",
        "/api/v2/tokens/issue",
        "/api/orders",
        "/unknown",
    ];

    for pass in 0..4 {
        let toks = match lex_nginx(NGINX_BASE_CONF) {
            Ok(t) => t,
            Err(_) => return 0xDEAD0001,
        };
        let arena = match parse_nginx_tokens(&toks) {
            Ok(a) => a,
            Err(_) => return 0xDEAD0002,
        };
        h = hash_arena(&arena, h ^ (pass as u64));
        let router = NginxRouter::from_arena(&arena);
        for u in uris {
            h = router.route_request("api.glorp.internal", u, &vars, h);
            h = router.route_request("edge.glorp.internal", u, &vars, h);
        }

        for k in 0..6 {
            let conf = build_procedural_conf(k + pass);
            let ptoks = match lex_nginx(&conf) {
                Ok(t) => t,
                Err(_) => return 0xDEAD0003,
            };
            let parena = match parse_nginx_tokens(&ptoks) {
                Ok(a) => a,
                Err(_) => return 0xDEAD0004,
            };
            h = hash_arena(&parena, h);
            let prouter = NginxRouter::from_arena(&parena);
            h = prouter.route_request("svc.internal", "/v1/items/42.JSON", &vars, h);
            h = prouter.route_request("svc.internal", "/route_3/info", &vars, h);
        }
    }
    h
}
