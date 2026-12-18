package main

KAT_DOC_1 :: `# CommonMark *Spec* **Compliance**

> Nested blockquote with ` + "`inline code`" + ` and ***triple emphasis***.
>
> 1. Ordered item one with *em* and **strong**
>    - Bullet subitem with ` + "``backtick ` inside``" + `
>    - Intraword foo_bar_baz vs foo*bar*baz
>
>    ` + "```" + `odin
>    fn main() { return 42; }
>    ` + "```" + `

Setext Heading
==============

See [CommonMark **spec**](https://spec.commonmark.org) and ![alt](img.png).

---

Rule of three: *foo**bar*** and foo***bar***baz.
`

CORPUS_DOC_A :: `## Architecture Overview

The **CommonMark** parser runs in *two* distinct phases:

1. Block container construction:
   - Opens ` + "`BlockQuote`" + ` and ` + "`ListItem`" + ` containers
   - Tracks lazy paragraph continuations
   - Handles ATX (` + "`###`" + `) and Setext (` + "`---`" + `) headings
2. Inline delimiter resolution:
   - Maintains a doubly-linked emphasis stack
   - Resolves ` + "`[links](https://example.com)`" + ` with bracket deactivation

> Note: backslash escapes \*stay literal\* and two spaces  
> produce a hard line break.

~~~rust
pub fn parse(input: &str) -> Ast {
    todo!()
}
~~~
`

CORPUS_DOC_B :: `### Release Notes v2.4

- Added **zero-copy** _delimiter stack_ matching
- Fixed ` + "``nested `backtick` spans``" + ` inside headings
- Improved list tightness detection:

  1. Tight vs loose item A

  2. Loose item B with second paragraph

> > Double nested quote with *nested **strong** text*
> > and a [deep link](https://wasm.fyi/glorp).

Final paragraph with trailing emphasis ***done***.
`
