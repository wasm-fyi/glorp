package main

type RegoOp uint8

const (
	OpAssignVar RegoOp = iota
	OpAssignVarOnce
	OpMakeNull
	OpMakeBool
	OpMakeInt
	OpMakeStr
	OpMakeArray
	OpMakeObject
	OpMakeSet
	OpDot
	OpScan
	OpEqual
	OpNotEqual
	OpLt
	OpGte
	OpHasPrefix
	OpSetAdd
	OpObjectInsert
	OpArrayAppend
	OpCallRule
	OpResultSetAdd
	OpReturnLocal
	OpCheckLenGte
)

type RegoStmt struct {
	Op      RegoOp
	Dst     uint8
	Src     uint8
	Src2    uint8
	Key     string
	ImmInt  int64
	ImmBool bool
	RuleID  uint16
	Block   []RegoStmt // nested block for OpScan iteration
}

type RegoPlan struct {
	ID    uint16
	Name  string
	Stmts []RegoStmt
}

type PolicyTrieNode struct {
	Field    string
	Children map[string]*PolicyTrieNode
	PlanIDs  []uint16
}

func NewPolicyTrie() *PolicyTrieNode {
	return &PolicyTrieNode{
		Children: make(map[string]*PolicyTrieNode),
	}
}

func (t *PolicyTrieNode) Insert(pathKeys []string, planID uint16) {
	cur := t
	for _, k := range pathKeys {
		next, ok := cur.Children[k]
		if !ok {
			next = NewPolicyTrie()
			next.Field = k
			cur.Children[k] = next
		}
		cur = next
	}
	cur.PlanIDs = append(cur.PlanIDs, planID)
}

func (t *PolicyTrieNode) Match(input *JsonNode, out *[]uint16) {
	*out = append(*out, t.PlanIDs...)
	if input == nil || input.Kind != JObject {
		return
	}
	for k, child := range t.Children {
		if child.Field == "*" {
			for i := range input.Obj {
				child.Match(input.Obj[i].Val, out)
			}
			continue
		}
		if sub := input.Get(k); sub != nil {
			if sub.Kind == JStr {
				if leaf, ok := child.Children[sub.Str]; ok {
					leaf.Match(input, out)
				}
			} else {
				child.Match(sub, out)
			}
		}
	}
}
