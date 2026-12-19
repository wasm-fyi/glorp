use crate::lexer::{ArgToken, Token};
use smallvec::SmallVec;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum BlockKind {
    Root,
    Events,
    Http,
    Stream,
    Upstream,
    Server,
    Location,
    If,
    Map,
    Types,
    LimitExcept,
    Other,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LocationModifier {
    Prefix,
    Exact,              // =
    PreferentialPrefix, // ^~
    Regex,              // ~
    RegexCaseInsens,    // ~*
    Named,              // @name
}

#[derive(Clone, Debug)]
pub struct Directive {
    pub name: String,
    pub args: SmallVec<[ArgToken; 4]>,
    pub child_block: Option<usize>,
    pub loc_mod: Option<LocationModifier>,
}

#[derive(Clone, Debug)]
pub struct BlockNode {
    pub id: usize,
    pub parent: Option<usize>,
    pub kind: BlockKind,
    pub header_args: SmallVec<[ArgToken; 4]>,
    pub loc_mod: Option<LocationModifier>,
    pub directives: Vec<Directive>,
    pub children: Vec<usize>,
}

#[derive(Debug)]
pub struct NginxArena {
    pub blocks: Vec<BlockNode>,
    pub total_directives: usize,
    pub total_interpolations: usize,
}

fn classify_block(name: &str) -> BlockKind {
    match name {
        "events" => BlockKind::Events,
        "http" => BlockKind::Http,
        "stream" => BlockKind::Stream,
        "upstream" => BlockKind::Upstream,
        "server" => BlockKind::Server,
        "location" => BlockKind::Location,
        "if" => BlockKind::If,
        "map" => BlockKind::Map,
        "types" => BlockKind::Types,
        "limit_except" => BlockKind::LimitExcept,
        _ => BlockKind::Other,
    }
}

fn parse_loc_modifier(args: &[ArgToken]) -> (LocationModifier, usize) {
    if args.is_empty() {
        return (LocationModifier::Prefix, 0);
    }
    match args[0].raw.as_str() {
        "=" => (LocationModifier::Exact, 1),
        "^~" => (LocationModifier::PreferentialPrefix, 1),
        "~" => (LocationModifier::Regex, 1),
        "~*" => (LocationModifier::RegexCaseInsens, 1),
        s if s.starts_with('@') => (LocationModifier::Named, 0),
        _ => (LocationModifier::Prefix, 0),
    }
}

pub fn parse_nginx_tokens(tokens: &[Token]) -> Result<NginxArena, &'static str> {
    let mut arena = NginxArena {
        blocks: vec![BlockNode {
            id: 0,
            parent: None,
            kind: BlockKind::Root,
            header_args: SmallVec::new(),
            loc_mod: None,
            directives: Vec::new(),
            children: Vec::new(),
        }],
        total_directives: 0,
        total_interpolations: 0,
    };

    let mut pos = 0usize;
    parse_block_body(&mut arena, 0, tokens, &mut pos, false)?;
    Ok(arena)
}

fn parse_block_body(
    arena: &mut NginxArena,
    block_id: usize,
    tokens: &[Token],
    pos: &mut usize,
    expect_rbrace: bool,
) -> Result<(), &'static str> {
    while *pos < tokens.len() {
        match &tokens[*pos] {
            Token::RBrace => {
                if !expect_rbrace {
                    return Err("unexpected '}' at root");
                }
                *pos += 1;
                return Ok(());
            }
            Token::Semicolon => {
                *pos += 1;
            }
            Token::LBrace => {
                return Err("unexpected '{' without directive name");
            }
            Token::Arg(name_tok) => {
                let name = name_tok.raw.clone();
                *pos += 1;
                let mut args: SmallVec<[ArgToken; 4]> = SmallVec::new();
                while *pos < tokens.len() {
                    match &tokens[*pos] {
                        Token::Arg(a) => {
                            arena.total_interpolations += a
                                .parts
                                .iter()
                                .filter(|p| matches!(p, crate::lexer::InterpPart::Var(_)))
                                .count();
                            args.push(a.clone());
                            *pos += 1;
                        }
                        Token::Semicolon => {
                            *pos += 1;
                            arena.total_directives += 1;
                            arena.blocks[block_id].directives.push(Directive {
                                name,
                                args,
                                child_block: None,
                                loc_mod: None,
                            });
                            break;
                        }
                        Token::LBrace => {
                            *pos += 1;
                            let kind = classify_block(&name);
                            let mut loc_mod = None;
                            let mut hdr_args = args.clone();
                            if kind == BlockKind::Location {
                                let (m, skip) = parse_loc_modifier(&args);
                                loc_mod = Some(m);
                                if skip > 0 && args.len() > skip {
                                    hdr_args = args[skip..].iter().cloned().collect();
                                }
                            }
                            let child_id = arena.blocks.len();
                            arena.blocks.push(BlockNode {
                                id: child_id,
                                parent: Some(block_id),
                                kind,
                                header_args: hdr_args,
                                loc_mod,
                                directives: Vec::new(),
                                children: Vec::new(),
                            });
                            arena.blocks[block_id].children.push(child_id);
                            arena.total_directives += 1;
                            arena.blocks[block_id].directives.push(Directive {
                                name,
                                args,
                                child_block: Some(child_id),
                                loc_mod,
                            });
                            parse_block_body(arena, child_id, tokens, pos, true)?;
                            break;
                        }
                        Token::RBrace => {
                            return Err("unexpected '}' inside directive");
                        }
                    }
                }
            }
        }
    }
    if expect_rbrace {
        return Err("missing closing '}'");
    }
    Ok(())
}
