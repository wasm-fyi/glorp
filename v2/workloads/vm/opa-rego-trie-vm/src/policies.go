package main

import (
	"fmt"
	"strings"
)

// Builds Rego IR plans:
// Plan 0: trusted_registries_check(input, data) -> virtual doc bool (memoized)
// Plan 1: collect_container_violations(input, data) -> set of violation strings
// Plan 2: rbac_role_match(input, data) -> virtual doc bool (memoized)
// Plan 3: main admission decision plan combining RBAC + container scan + quota check
func buildPolicySuite() (*RegoVM, *JsonNode) {
	dataJSON := `{
		"trusted_prefix": "ghcr.io/corp/",
		"max_replicas": 12,
		"role_perms": {
			"platform-admin": "deploy",
			"release-bot": "deploy",
			"viewer": "read"
		}
	}`
	dataDoc, _ := ParseJSON([]byte(dataJSON))

	// Plan 0: check whether input.user is authorized via role_perms[input.role] == input.action
	planRBAC := &RegoPlan{
		ID:   0,
		Name: "rbac_allow",
		Stmts: []RegoStmt{
			{Op: OpDot, Src: 0, Key: "role", Dst: 2},
			{Op: OpDot, Src: 0, Key: "action", Dst: 3},
			{Op: OpDot, Src: 1, Key: "role_perms", Dst: 4},
			{Op: OpMakeBool, ImmBool: false, Dst: 10},
			{Op: OpScan, Src: 4, Src2: 5, Dst: 6, Block: []RegoStmt{
				{Op: OpAssignVarOnce, Src: 2, Dst: 5},
				{Op: OpAssignVarOnce, Src: 3, Dst: 6},
				{Op: OpMakeBool, ImmBool: true, Dst: 10},
			}},
			{Op: OpReturnLocal, Src: 10},
		},
	}

	// Plan 1: scan input.containers, collect untrusted images or privileged flags into MakeSet reg 11
	planViolations := &RegoPlan{
		ID:   1,
		Name: "violations",
		Stmts: []RegoStmt{
			{Op: OpMakeSet, Dst: 11},
			{Op: OpDot, Src: 0, Key: "containers", Dst: 2},
			{Op: OpMakeStr, Key: "untrusted-image", Dst: 12},
			{Op: OpMakeStr, Key: "privileged-root", Dst: 13},
			{Op: OpMakeBool, ImmBool: true, Dst: 14},
			{Op: OpScan, Src: 2, Src2: 3, Dst: 4, Block: []RegoStmt{
				{Op: OpDot, Src: 4, Key: "image", Dst: 5},
				{Op: OpHasPrefix, Src: 5, Key: "ghcr.io/corp/"},
				{Op: OpDot, Src: 4, Key: "privileged", Dst: 6},
				{Op: OpEqual, Src: 6, Src2: 14},
				{Op: OpSetAdd, Dst: 11, Src: 13},
			}},
			{Op: OpScan, Src: 2, Src2: 3, Dst: 4, Block: []RegoStmt{
				{Op: OpDot, Src: 4, Key: "image", Dst: 5},
				{Op: OpMakeStr, Key: "docker.io/legacy", Dst: 15},
				{Op: OpEqual, Src: 5, Src2: 15},
				{Op: OpSetAdd, Dst: 11, Src: 12},
			}},
			{Op: OpReturnLocal, Src: 11},
		},
	}

	// Plan 2: main admission policy evaluated via Trie
	planAdmission := &RegoPlan{
		ID:   2,
		Name: "admission_decision",
		Stmts: []RegoStmt{
			{Op: OpMakeObject, Dst: 20},
			{Op: OpCallRule, RuleID: 0, Src: 0, Dst: 21}, // rbac_allow
			{Op: OpCallRule, RuleID: 1, Src: 0, Dst: 22}, // violations set
			{Op: OpDot, Src: 0, Key: "replicas", Dst: 23},
			{Op: OpDot, Src: 1, Key: "max_replicas", Dst: 24},
			{Op: OpMakeInt, ImmInt: 1, Dst: 25},
			{Op: OpGte, Src: 23, Src2: 25},
			{Op: OpLt, Src: 23, Src2: 24},
			{Op: OpMakeStr, Key: "rbac", Dst: 26},
			{Op: OpObjectInsert, Dst: 20, Src: 26, Src2: 21},
			{Op: OpMakeStr, Key: "violations", Dst: 27},
			{Op: OpObjectInsert, Dst: 20, Src: 27, Src2: 22},
			{Op: OpResultSetAdd, Src: 20},
		},
	}

	// Plan 3: quota audit check for Pod workloads
	planPodAudit := &RegoPlan{
		ID:   3,
		Name: "pod_audit",
		Stmts: []RegoStmt{
			{Op: OpDot, Src: 0, Key: "containers", Dst: 2},
			{Op: OpCheckLenGte, Src: 2, ImmInt: 1},
			{Op: OpMakeStr, Key: "pod-audited", Dst: 3},
			{Op: OpResultSetAdd, Src: 3},
		},
	}

	trie := NewPolicyTrie()
	trie.Insert([]string{"kind", "Deployment"}, 2)
	trie.Insert([]string{"kind", "StatefulSet"}, 2)
	trie.Insert([]string{"kind", "Pod"}, 3)
	trie.Insert([]string{"kind", "Pod"}, 2)

	vm := NewRegoVM([]*RegoPlan{planRBAC, planViolations, planAdmission, planPodAudit}, trie)
	return vm, dataDoc
}

func synthAdmissionInput(i int) []byte {
	kinds := [3]string{"Deployment", "StatefulSet", "Pod"}
	roles := [4]string{"platform-admin", "release-bot", "viewer", "guest"}
	actions := [2]string{"deploy", "read"}
	imgs := [3]string{"ghcr.io/corp/api:v2", "ghcr.io/corp/worker:v4", "docker.io/legacy"}

	k := kinds[i%3]
	r := roles[(i/3)%4]
	a := actions[(i/2)%2]
	replicas := 1 + (i*5)%15
	priv1 := "false"
	if i%5 == 0 {
		priv1 = "true"
	}
	img1 := imgs[i%3]
	img2 := imgs[(i+1)%3]

	// Repeat several inputs mod 16 to exercise virtual-document memoization cache hits
	var b strings.Builder
	fmt.Fprintf(&b,
		`{"kind":"%s","role":"%s","action":"%s","replicas":%d,"containers":[{"image":"%s","privileged":%s},{"image":"%s","privileged":false}]}`,
		k, r, a, replicas, img1, priv1, img2,
	)
	return []byte(b.String())
}

func runRegoVM() uint64 {
	vm, dataDoc := buildPolicySuite()
	var h uint64 = 14695981039346656037

	for i := 0; i < 48; i++ {
		raw := synthAdmissionInput(i % 16)
		inDoc, ok := ParseJSON(raw)
		if !ok {
			continue
		}
		res := vm.EvaluatePolicy(inDoc, dataDoc)
		h ^= uint64(len(res)) * 0x9e3779b97f4a7c15
		for _, r := range res {
			h ^= r.ComputeHash()
			h *= 1099511628211
		}
	}

	h ^= vm.MemoHits * 0xbf58476d1ce4e5b9
	h ^= vm.MemoMisses * 0x94d049bb133111eb
	h ^= vm.Steps ^ (vm.Backtracks << 20)
	return h
}
