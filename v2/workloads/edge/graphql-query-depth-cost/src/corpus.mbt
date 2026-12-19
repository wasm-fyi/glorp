///|
pub struct QueryCase {
  query : String
  expect_allowed : Bool
  expect_reason : Int
}

///|
pub fn get_query_corpus() -> Array[QueryCase] {
  [
    // 0: Realistic multi-fragment GitHub-style dashboard query (Allowed)
    {
      query:
        #|query Dashboard($limit: Int = 10, $withEmail: Boolean = false) {
        #|  viewer {
        #|    ...UserIdentity
        #|    repositories(first: $limit) {
        #|      ...RepoCard
        #|      issues(first: 5) {
        #|        title
        #|        author { login }
        #|        comments(first: 3) {
        #|          body
        #|          author { login }
        #|        }
        #|      }
        #|    }
        #|  }
        #|}
        #|fragment UserIdentity on User {
        #|  id
        #|  login
        #|  email @include(if: $withEmail)
        #|  avatar { url }
        #|}
        #|fragment RepoCard on Repository {
        #|  id
        #|  name
        #|  owner { ...UserIdentity }
        #|}
      ,
      expect_allowed: true,
      expect_reason: 0,
    },
    // 1: Union / inline fragments over SearchResult (Allowed)
    {
      query:
        #|query SearchEdge($q: String!) {
        #|  search(query: $q, first: 8) {
        #|    ... on Repository {
        #|      name
        #|      stargazers(first: 4) { login }
        #|    }
        #|    ... on Issue {
        #|      title
        #|      comments(first: 2) { body }
        #|    }
        #|    ... on PullRequest {
        #|      title
        #|      reviews(first: 3) { author { login } }
        #|    }
        #|  }
        #|}
      ,
      expect_allowed: true,
      expect_reason: 0,
    },
    // 2: Shorthand query with directives & skip (Allowed)
    {
      query:
        #|{
        #|  primary: user(login: "alice") {
        #|    id
        #|    login
        #|    followers(first: 10) @skip(if: true) {
        #|      login
        #|      followers(first: 20) { login }
        #|    }
        #|  }
        #|  backup: user(login: "bob") { id login }
        #|}
      ,
      expect_allowed: true,
      expect_reason: 0,
    },
    // 3: Mutation with nested response selection (Allowed)
    {
      query:
        #|mutation PostIssue($input: IssueInput) {
        #|  createIssue(input: { title: "Edge bug", labels: ["v2", "gql"] }) {
        #|    id
        #|    title
        #|    author { login }
        #|    labels { name }
        #|  }
        #|}
      ,
      expect_allowed: true,
      expect_reason: 0,
    },
    // 4: Cyclic fragment spread attack (Rejected: reason 2 = FragmentCycle)
    {
      query:
        #|query CycleAttack {
        #|  viewer { ...FragA }
        #|}
        #|fragment FragA on User { id ...FragB }
        #|fragment FragB on User { login ...FragC }
        #|fragment FragC on User { email ...FragA }
      ,
      expect_allowed: false,
      expect_reason: 2,
    },
    // 5: Unknown fragment reference (Rejected: reason 3 = UnknownFragment)
    {
      query: "query Missing { viewer { ...DoesNotExist } }",
      expect_allowed: false,
      expect_reason: 3,
    },
    // 6: Introspection probe blocked by firewall (Rejected: reason 4 = IntrospectionBlocked)
    {
      query: "query Probe { __schema { types { name fields { name } } } }",
      expect_allowed: false,
      expect_reason: 4,
    },
    // 7: Depth bomb exceeding max_depth=7 (Rejected: reason 5 = MaxDepthExceeded)
    {
      query:
        #|query DepthBomb {
        #|  user {
        #|    repositories(first: 1) {
        #|      issues(first: 1) {
        #|        comments(first: 1) {
        #|          author {
        #|            repositories(first: 1) {
        #|              owner {
        #|                followers(first: 1) {
        #|                  login
        #|                }
        #|              }
        #|            }
        #|          }
        #|        }
        #|      }
        #|    }
        #|  }
        #|}
      ,
      expect_allowed: false,
      expect_reason: 5,
    },
    // 8: Alias-amplification DoS exceeding max_aliases=8 (Rejected: reason 6 = AliasLimitExceeded)
    {
      query:
        #|{
        #|  a1: user { id } a2: user { id } a3: user { id }
        #|  a4: user { id } a5: user { id } a6: user { id }
        #|  a7: user { id } a8: user { id } a9: user { id }
        #|  a10: user { id }
        #|}
      ,
      expect_allowed: false,
      expect_reason: 6,
    },
    // 9: Pagination multiplier cost explosion exceeding max_cost=2500 (Rejected: reason 7 = MaxCostExceeded)
    {
      query:
        #|query CostBomb {
        #|  organizations(first: 40) {
        #|    repositories(first: 30) {
        #|      issues(first: 20) {
        #|        comments(first: 10) {
        #|          body
        #|          author { login }
        #|        }
        #|      }
        #|    }
        #|  }
        #|}
      ,
      expect_allowed: false,
      expect_reason: 7,
    },
    // 10: Malformed syntax query (Rejected: reason 1 = ParseError)
    {
      query: "query Broken { viewer { id login ",
      expect_allowed: false,
      expect_reason: 1,
    },
    // 11: Multi-fragment shared reuse (memoization test, Allowed)
    {
      query:
        #|query SharedFrags {
        #|  repo1: repository(name: "glorp") { ...RepoFull }
        #|  repo2: repository(name: "wasm") { ...RepoFull }
        #|}
        #|fragment RepoFull on Repository {
        #|  id
        #|  name
        #|  owner { ...MiniUser }
        #|  pullRequests(first: 4) {
        #|    title
        #|    author { ...MiniUser }
        #|    reviews(first: 2) { author { ...MiniUser } }
        #|  }
        #|}
        #|fragment MiniUser on User { id login }
      ,
      expect_allowed: true,
      expect_reason: 0,
    },
  ]
}
