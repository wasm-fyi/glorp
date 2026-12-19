import {
  METHOD_GET,
  METHOD_POST,
  METHOD_PUT,
  METHOD_DELETE,
  METHOD_PATCH,
  addRoute,
} from "./router";

export class QuerySpec {
  method: u32;
  path: string;
  constructor(method: u32, path: string) {
    this.method = method;
    this.path = path;
  }
}

export function installApiRoutes(): void {
  addRoute(METHOD_GET, "/", 100);
  addRoute(METHOD_GET, "/healthz", 101);
  addRoute(METHOD_GET, "/readyz", 102);
  addRoute(METHOD_GET, "/metrics", 103);
  addRoute(METHOD_GET, "/api/v1/status", 104);
  addRoute(METHOD_GET, "/api/v2/status", 105);
  addRoute(METHOD_POST, "/api/v2/auth/login", 106);
  addRoute(METHOD_POST, "/api/v2/auth/logout", 107);
  addRoute(METHOD_POST, "/api/v2/auth/refresh", 108);
  addRoute(METHOD_GET, "/api/v2/users", 109);
  addRoute(METHOD_POST, "/api/v2/users", 110);
  addRoute(METHOD_GET, "/api/v2/users/new", 111);
  addRoute(METHOD_GET, "/api/v2/users/me", 112);
  addRoute(METHOD_GET, "/api/v2/users/:id", 113);
  addRoute(METHOD_PUT, "/api/v2/users/:id", 114);
  addRoute(METHOD_DELETE, "/api/v2/users/:id", 115);
  addRoute(METHOD_GET, "/api/v2/users/:id/profile", 116);
  addRoute(METHOD_GET, "/api/v2/users/:id/projects", 117);
  addRoute(METHOD_GET, "/api/v2/users/:id/settings", 118);
  addRoute(METHOD_PATCH, "/api/v2/users/:id/settings", 119);
  addRoute(METHOD_GET, "/api/v2/orgs/:org/members", 120);
  addRoute(METHOD_POST, "/api/v2/orgs/:org/members", 121);
  addRoute(METHOD_GET, "/api/v2/orgs/:org/members/:user", 122);
  addRoute(METHOD_GET, "/api/v2/orgs/:org/repos", 123);
  addRoute(METHOD_GET, "/api/v2/orgs/:org/repos/:repo", 124);
  addRoute(METHOD_GET, "/api/v2/orgs/:org/repos/:repo/issues", 125);
  addRoute(METHOD_POST, "/api/v2/orgs/:org/repos/:repo/issues", 126);
  addRoute(METHOD_GET, "/api/v2/orgs/:org/repos/:repo/issues/:num", 127);
  addRoute(METHOD_GET, "/api/v2/orgs/:org/repos/:repo/pulls/:num/files", 128);
  addRoute(METHOD_GET, "/api/v2/orgs/:org/repos/:repo/blob/*filepath", 129);
  addRoute(METHOD_GET, "/api/v2/webhooks/github", 130);
  addRoute(METHOD_GET, "/api/v2/webhooks/stripe", 131);
  addRoute(METHOD_GET, "/api/v2/webhooks/:provider/events", 132);
  addRoute(METHOD_GET, "/static/*filepath", 133);
  addRoute(METHOD_GET, "/assets/fonts/*filepath", 134);
  addRoute(METHOD_GET, "/assets/images/*filepath", 135);
  addRoute(METHOD_GET, "/graphql/playground", 136);
  addRoute(METHOD_POST, "/graphql", 137);
}

export const BENCH_QUERIES: StaticArray<QuerySpec> = [
  new QuerySpec(METHOD_GET, "/"),
  new QuerySpec(METHOD_GET, "/healthz"),
  new QuerySpec(METHOD_GET, "/api/v2/status"),
  new QuerySpec(METHOD_POST, "/api/v2/auth/login"),
  new QuerySpec(METHOD_GET, "/api/v2/users/new"),
  new QuerySpec(METHOD_GET, "/api/v2/users/me"),
  new QuerySpec(METHOD_GET, "/api/v2/users/newman"), // backtracks from 'new' static branch to :id!
  new QuerySpec(METHOD_GET, "/api/v2/users/42"),
  new QuerySpec(METHOD_DELETE, "/api/v2/users/42"),
  new QuerySpec(METHOD_GET, "/api/v2/users/42/profile"),
  new QuerySpec(METHOD_GET, "/api/v2/users/42/projects"),
  new QuerySpec(METHOD_PATCH, "/api/v2/users/alice/settings"),
  new QuerySpec(METHOD_GET, "/api/v2/orgs/wasmfyi/members/bob"),
  new QuerySpec(METHOD_GET, "/api/v2/orgs/wasmfyi/repos/glorp"),
  new QuerySpec(METHOD_POST, "/api/v2/orgs/wasmfyi/repos/glorp/issues"),
  new QuerySpec(METHOD_GET, "/api/v2/orgs/wasmfyi/repos/glorp/issues/991"),
  new QuerySpec(METHOD_GET, "/api/v2/orgs/wasmfyi/repos/glorp/pulls/77/files"),
  new QuerySpec(METHOD_GET, "/api/v2/orgs/wasmfyi/repos/glorp/blob/v2/workloads/parsing/main.ts"),
  new QuerySpec(METHOD_GET, "/api/v2/webhooks/github"),
  new QuerySpec(METHOD_GET, "/api/v2/webhooks/gitlab/events"),
  new QuerySpec(METHOD_GET, "/static/css/app.min.css"),
  new QuerySpec(METHOD_GET, "/assets/fonts/inter/inter-var.woff2"),
  new QuerySpec(METHOD_GET, "/assets/images/logo.svg"),
  new QuerySpec(METHOD_GET, "/graphql/playground"),
  new QuerySpec(METHOD_POST, "/graphql"),
  new QuerySpec(METHOD_PUT, "/api/v2/status"), // method mismatch -> -1
  new QuerySpec(METHOD_GET, "/api/v3/unknown"), // 404 -> -1
  new QuerySpec(METHOD_GET, "/api/v2/users/42/unknown"), // 404 -> -1
];
