///|
pub fn build_haskell_corpus() -> Array[String] {
  [
    // 1. Monadic Parser Combinator module with nested `do`, `let ... in`, `case ... of`, `where`
    (
      #|module Text.MiniParsec (Parser, runParser, many1, sepBy) where
      #|
      #|import Data.Char
      #|import Control.Monad
      #|
      #|newtype Parser a = Parser (String -> Maybe (a, String))
      #|
      #|data ParseTree a
      #|  = Leaf a
      #|  | Branch String [ParseTree a]
      #|  deriving (Eq, Show)
      #|
      #|runParser :: Parser a -> String -> Maybe (a, String)
      #|runParser (Parser f) input = f input
      #|
      #|bindParser :: Parser a -> (a -> Parser b) -> Parser b
      #|bindParser pa f = Parser (\inp ->
      #|  case runParser pa inp of
      #|    Nothing -> Nothing
      #|    Just (x, rest) ->
      #|      let nextP = f x
      #|          traceTag = "step"
      #|      in runParser nextP rest)
      #|
      #|exprBlock :: Parser Int
      #|exprBlock = do
      #|    x <- digitP
      #|    let doubled = x * 2
      #|        adjusted = doubled + 1
      #|    y <- case adjusted > 5 of
      #|      True -> do
      #|        z <- digitP
      #|        pure (adjusted + z)
      #|      False -> pure adjusted
      #|    pure (combine x y)
      #|  where
      #|    combine a b
      #|      | a > b     = a - b
      #|      | a == b    = a * 2
      #|      | otherwise = a + b
      #|    digitP = pure 7
    ),
    // 2. Functional Red-Black Tree + Quicksort with guards, list comprehensions, `where`, and nested comments
    (
      #|{- Functional Tree & Sorting Module
      #|   {- nested block comment testing offside recovery -}
      #|-}
      #|data Color = Red | Black deriving (Eq, Show)
      #|data Tree a = Empty | Node Color (Tree a) a (Tree a) deriving (Eq)
      #|
      #|insertTree :: Ord a => a -> Tree a -> Tree a
      #|insertTree x s = makeBlack (ins s)
      #|  where
      #|    makeBlack (Node _ a y b) = Node Black a y b
      #|    makeBlack Empty = Empty
      #|    ins Empty = Node Red Empty x Empty
      #|    ins t@(Node color a y b)
      #|      | x < y     = balance color (ins a) y b
      #|      | x > y     = balance color a y (ins b)
      #|      | otherwise = t
      #|
      #|qsort :: [Int] -> [Int]
      #|qsort [] = []
      #|qsort (p:xs) = qsort lesser ++ [p] ++ qsort greater
      #|  where
      #|    lesser  = [y | y <- xs, y <= p]
      #|    greater = [y | y <- xs, y > p]
      #|
      #|pairsFiltered :: [Int] -> [(Int, Int)]
      #|pairsFiltered xs = [(a, b) | a <- xs, b <- xs, let s = a + b, s > 10]
    ),
    // 3. Mixed explicit braces + tab-indented `do`/`let`/`where` blocks + operator precedence
    (
      #|module Eval.StateMachine where
      #|
      #|type Env = [(String, Int)]
      #|
      #|evalStmt :: Env -> String -> Int
      #|evalStmt env key =
      #|	let base = case lookupKey key env of
      #|		Nothing -> 0
      #|		Just v  -> v + 10
      #|	    bonus = if base > 20 then base * 2 else base + 3
      #|	in bonus
      #|  where
      #|    lookupKey k [] = Nothing
      #|    lookupKey k ((x, val):rest)
      #|      | k == x    = Just val
      #|      | otherwise = lookupKey k rest
      #|
      #|explicitMix :: Int -> Int
      #|explicitMix n = do { a <- pure (n + 1); let { b = a * 3; c = b - 2 }; pure (a + c) }
    ),
  ]
}
