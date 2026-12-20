package main

// Rich real-world GraphQL SDL Schema exercising every TypeSystem construct
GRAPHQL_SCHEMA_SDL :: `
# Production Code Hosting & Commerce GraphQL Schema
# Exercises descriptions, block-string dedent, directives, interfaces, unions, inputs, extensions.

"""
Root schema entry points for the Federated Repository & Issue GraphQL API.
Supports queries, mutations, and live event subscriptions.
"""
schema {
  query: Query
  mutation: Mutation
  subscription: Subscription
}

"""ISO-8601 UTC timestamp scalar."""
scalar DateTime @specifiedBy(url: "https://scalars.graphql.org/andimarek/date-time")

"""Arbitrary JSON metadata payload."""
scalar JSON

enum CacheScope {
  PUBLIC
  PRIVATE
}

enum IssueState {
  OPEN
  CLOSED
  ARCHIVED @deprecated(reason: "Use CLOSED with reason label instead.")
}

enum Role {
  ANONYMOUS
  USER
  MAINTAINER
  ADMIN
}

directive @cacheControl(
  maxAge: Int = 60
  scope: CacheScope = PUBLIC
) on FIELD_DEFINITION | OBJECT | INTERFACE

directive @auth(requires: Role = USER) on FIELD_DEFINITION | OBJECT | QUERY | MUTATION

directive @tag(name: String!) repeatable on FIELD_DEFINITION | OBJECT | INTERFACE | FIELD

"""
Global object identification interface per Relay specification.
"""
interface Node {
  id: ID!
}

"""
Timestamped entity interface implementing Node (GraphQL Oct 2021 interface-implements-interface).
"""
interface Timestamped implements Node {
  id: ID!
  createdAt: DateTime!
  updatedAt: DateTime!
}

interface Starrable {
  stargazerCount: Int!
  viewerHasStarred: Boolean!
}

type User implements Node & Timestamped @cacheControl(maxAge: 120) {
  id: ID!
  createdAt: DateTime!
  updatedAt: DateTime!
  login: String!
  displayName: String
  bio: String
  email: String @auth(requires: USER)
  repositories(first: Int = 10, after: String): [Repository!]!
}

type Label implements Node {
  id: ID!
  name: String!
  color: String!
  description: String
}

type Repository implements Node & Timestamped & Starrable
  @tag(name: "core")
  @tag(name: "public-api")
{
  id: ID!
  createdAt: DateTime!
  updatedAt: DateTime!
  name: String!
  owner: User!
  description: String
  isPrivate: Boolean!
  stargazerCount: Int!
  viewerHasStarred: Boolean!
  issues(states: [IssueState!], first: Int = 20): [Issue!]!
  pullRequests(first: Int = 20): [PullRequest!]!
}

type Issue implements Node & Timestamped {
  id: ID!
  createdAt: DateTime!
  updatedAt: DateTime!
  number: Int!
  title: String!
  body: String!
  state: IssueState!
  author: User!
  labels: [Label!]!
  comments(first: Int = 50): [Comment!]!
}

type PullRequest implements Node & Timestamped {
  id: ID!
  createdAt: DateTime!
  updatedAt: DateTime!
  number: Int!
  title: String!
  merged: Boolean!
  additions: Int!
  deletions: Int!
  author: User!
  reviewers: [User!]!
}

type Comment implements Node & Timestamped {
  id: ID!
  createdAt: DateTime!
  updatedAt: DateTime!
  body: String!
  author: User!
}

union SearchResult = Repository | Issue | PullRequest | User

input SearchFilter {
  query: String!
  limit: Int = 25
  includeArchived: Boolean = false
  states: [IssueState!]
  metadata: JSON
}

input CreateIssueInput {
  repositoryId: ID!
  title: String!
  body: String = ""
  labelIds: [ID!]
}

type CreateIssuePayload {
  issue: Issue!
  clientMutationId: String
}

type Query {
  node(id: ID!): Node
  viewer: User @auth(requires: USER)
  repository(owner: String!, name: String!): Repository @cacheControl(maxAge: 30)
  search(filter: SearchFilter!): [SearchResult!]!
}

type Mutation {
  createIssue(input: CreateIssueInput!): CreateIssuePayload! @auth(requires: USER)
  starRepository(repositoryId: ID!): Repository! @auth(requires: USER)
}

type Subscription {
  issueUpdated(repositoryId: ID!): Issue!
}

extend type Query {
  healthCheck: Boolean!
  topRepositories(limit: Int = 10): [Repository!]!
}
`

EXEC_QUERY_1 :: `
# Complex multi-fragment query with union inline fragments, directives, and aliases
query RepoDashboard(
  $owner: String!,
  $repo: String!,
  $withComments: Boolean = true,
  $skipMeta: Boolean = false,
  $states: [IssueState!] = [OPEN]
) @auth(requires: USER) {
  repo: repository(owner: $owner, name: $repo) {
    ...RepoSummary
    owner {
      ...UserCard
    }
    openIssues: issues(states: $states, first: 15) {
      ...IssueDetails
      comments(first: 10) @include(if: $withComments) {
        id
        body
        author {
          ...UserCard
        }
      }
    }
    pullRequests(first: 5) @skip(if: $skipMeta) {
      id
      number
      title
      merged
      additions
      deletions
      author {
        ...UserCard
      }
    }
  }
  healthCheck
}

fragment RepoSummary on Repository {
  id
  name @tag(name: "primary") @tag(name: "indexed")
  description
  stargazerCount
  viewerHasStarred
  createdAt
}

fragment UserCard on User {
  id
  login
  displayName
}

fragment IssueDetails on Issue {
  id
  number
  title
  state
  labels {
    id
    name
    color
  }
}
`

EXEC_QUERY_2 :: `
# Search across Union types with Inline Fragments + Named Fragments + Object Literal Args
query GlobalSearch($q: String!, $lim: Int = 20, $showBio: Boolean!) {
  search(filter: { query: $q, limit: $lim, includeArchived: false, states: [OPEN, CLOSED] }) {
    __typename
    ... on Repository {
      id
      name
      stargazerCount
      owner {
        login
      }
    }
    ... on Issue {
      id
      number
      title
      state
      ...AuditStamp
    }
    ... on PullRequest {
      id
      number
      title
      merged
      ...AuditStamp
    }
    ... on User {
      id
      login
      bio @include(if: $showBio)
    }
  }
}

fragment AuditStamp on Timestamped {
  createdAt
  updatedAt
}
`

EXEC_MUTATION_3 :: `
mutation FileAndStarIssue(
  $repoId: ID!,
  $title: String!,
  $body: String = """
    Steps to reproduce:
      1. Parse GraphQL SDL
      2. Validate directives & fragments
  """,
  $labels: [ID!]
) @auth(requires: USER) {
  created: createIssue(input: {
    repositoryId: $repoId,
    title: $title,
    body: $body,
    labelIds: $labels
  }) {
    clientMutationId
    issue {
      id
      number
      title
      state
      author {
        login
      }
    }
  }
  starred: starRepository(repositoryId: $repoId) {
    id
    stargazerCount
    viewerHasStarred
  }
}
`

EXEC_SUBSCRIPTION_4 :: `
subscription WatchIssues($repoId: ID!, $includeLabels: Boolean = true) {
  issueUpdated(repositoryId: $repoId) {
    __typename
    id
    number
    title
    state
    updatedAt
    labels @include(if: $includeLabels) {
      name
      color
    }
  }
}
`

EXEC_SHORTHAND_5 :: `
{
  healthCheck
  topRepositories(limit: 5) {
    id
    name
    stargazerCount
    owner {
      id
      login
    }
  }
}
`

// Negative KAT queries verifying strict GraphQL validation rules catch spec violations
KAT_BAD_CYCLE_AND_VAR :: `
query BrokenCycle($unusedVar: Int) {
  repository(owner: "wasm", name: $missingVar) {
    ...FragA
  }
}
fragment FragA on Repository {
  id
  ...FragB
}
fragment FragB on Repository {
  name
  ...FragA
}
`

KAT_BAD_DIRECTIVES_AND_FIELD :: `
query BrokenDirectives($flag: Boolean!) {
  viewer {
    id @deprecated @skip(if: $flag) @skip(if: $flag)
    nonExistentField
  }
}
`

// Static buffer for procedurally generated GraphQL query variants
MAX_GEN_BUF :: 4096
g_gen_buf: [MAX_GEN_BUF]u8

gen_append :: proc "contextless" (n: ^u32, s: string) {
	b := transmute([]u8)s
	for i := 0; i < len(b) && n^ < MAX_GEN_BUF; i += 1 {
		g_gen_buf[n^] = b[i]
		n^ += 1
	}
}

gen_append_u32 :: proc "contextless" (n: ^u32, v: u32) {
	tmp: [12]u8
	k := 0
	x := v
	if x == 0 {
		tmp[0] = '0'
		k = 1
	} else {
		for x > 0 {
			tmp[k] = u8('0' + (x % 10))
			x /= 10
			k += 1
		}
	}
	for k > 0 && n^ < MAX_GEN_BUF {
		k -= 1
		g_gen_buf[n^] = tmp[k]
		n^ += 1
	}
}

build_procedural_query :: proc "contextless" (variant: u32) -> string {
	n: u32 = 0
	gen_append(&n, "query VariantQuery")
	gen_append_u32(&n, variant)
	gen_append(&n, "($owner: String!, $name: String!, $lim: Int = ")
	gen_append_u32(&n, 5 + (variant % 20))
	gen_append(&n, ", $flag: Boolean = true) {\n")
	gen_append(&n, "  # Procedural GraphQL query stressing SIMD comment & whitespace skip\n")
	gen_append(&n, "  top: topRepositories(limit: $lim) {\n")
	gen_append(&n, "    ...CoreRepo\n")
	gen_append(&n, "  }\n")
	gen_append(&n, "  target: repository(owner: $owner, name: $name) {\n")
	gen_append(&n, "    ...CoreRepo\n")
	gen_append(&n, "    issues(first: $lim) @include(if: $flag) {\n")
	gen_append(&n, "      id\n      number\n      title\n      state\n")
	if (variant & 1) == 0 {
		gen_append(&n, "      labels { id name color }\n")
	} else {
		gen_append(&n, "      comments(first: 4) { id body author { login } }\n")
	}
	gen_append(&n, "    }\n  }\n}\n")
	gen_append(&n, "fragment CoreRepo on Repository {\n  id\n  name\n  stargazerCount\n  owner { id login }\n}\n")
	return string(g_gen_buf[:n])
}
