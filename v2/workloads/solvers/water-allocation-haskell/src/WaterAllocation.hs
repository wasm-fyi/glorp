{-# LANGUAGE ForeignFunctionInterface #-}

module WaterAllocation where

import Data.List (foldl', sortOn)
import qualified Data.Map.Strict as Map
import Data.Word (Word32)

data Request = Request { district :: String, priority :: Int, litres :: Int }

requests :: [Request]
requests =
  [ Request "ridge" 4 26, Request "grove" 2 17, Request "harbor" 1 20
  , Request "grove" 5 24, Request "harbor" 3 14, Request "ridge" 1 18
  , Request "harbor" 4 11, Request "grove" 3 19, Request "ridge" 6 29
  ]

allocate :: (Map.Map String Int, Int) -> Request -> (Map.Map String Int, Int)
allocate (remaining, delivered) request =
  let available = Map.findWithDefault 0 (district request) remaining
      accepted = min available (litres request)
  in (Map.insert (district request) (available - accepted) remaining, delivered + accepted * priority request)

foreign export ccall benchmark :: IO Word32
benchmark :: IO Word32
benchmark = pure . fromIntegral $
  snd (foldl' allocate (capacities, 0) (sortOn (negate . priority) requests))
  where
    capacities = Map.fromList [("ridge", 50), ("grove", 49), ("harbor", 36)]
