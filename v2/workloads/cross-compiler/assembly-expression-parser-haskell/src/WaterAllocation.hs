{-# LANGUAGE ForeignFunctionInterface #-}

module WaterAllocation where

import Control.Applicative (liftA2)
import Control.Monad (void, when)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Except (runExceptT, throwE)
import Data.Array.IO (IOUArray, newArray, readArray, writeArray)
import System.Mem (performGC)
import Data.Word (Word32)

foreign export ccall benchmark :: IO Word32
benchmark :: IO Word32
benchmark = do
  value <- runApplication
  value `seq` performGC
  pure (fromIntegral value)

runApplication :: IO Int
runApplication = do
  scratch <- newArray (0, 14) 0 :: IO (IOUArray Int Int)
  v_token_stream <- newArray (0, 8191) 0 :: IO (IOUArray Int Int)
  v_costs <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
  v_leaves <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
  v_multiplier <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
        whileIO (liftA2 (<) (readArray scratch 1) (pure (30 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (128 :: Int))) $ do
            liftIO $ (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (37 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (pure (9 :: Int)))) >>= writeArray scratch 4
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
            whileIO (liftA2 (<) (readArray scratch 5) (readArray scratch 4)) $ do
              liftIO $ (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (7 :: Int))) (liftA2 (*) (readArray scratch 5) (pure (17 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (pure (3 :: Int)))) >>= writeArray scratch 6
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (pure (1000 :: Int)) (readArray scratch 6)) >>= uncurry (writeArray v_token_stream)
              liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) (liftA2 (+) (pure (13 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (19 :: Int))) (liftA2 (*) (readArray scratch 5) (pure (31 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (43 :: Int)))) (pure (113 :: Int)))) >>= uncurry (writeArray v_token_stream)
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (2 :: Int))) >>= writeArray scratch 2
              liftIO $ (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) >>= writeArray scratch 5
              pure ()
            liftIO $ (readArray scratch 4) >>= writeArray scratch 5
            whileIO (liftA2 (>) (readArray scratch 5) (pure (0 :: Int))) $ do
              liftIO $ (liftA2 (-) (readArray scratch 5) (pure (1 :: Int))) >>= writeArray scratch 5
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (pure (21 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (17 :: Int))) (liftA2 (*) (readArray scratch 5) (pure (13 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (37 :: Int)))) (pure (107 :: Int)))) >>= uncurry (writeArray v_token_stream)
              liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) (pure (0 :: Int)) >>= uncurry (writeArray v_token_stream)
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (2 :: Int))) >>= writeArray scratch 2
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
          whileIO (liftA2 (<) (readArray scratch 7) (readArray scratch 2)) $ do
            liftIO $ (((readArray scratch 7) >>= readArray v_token_stream)) >>= writeArray scratch 12
            ifIO (liftA2 (>=) (readArray scratch 12) (pure (1000 :: Int))) (do
              liftIO $ liftA2 (,) (readArray scratch 8) (pure (0 :: Int)) >>= uncurry (writeArray v_costs)
              liftIO $ liftA2 (,) (readArray scratch 8) (pure (0 :: Int)) >>= uncurry (writeArray v_leaves)
              liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 (-) (readArray scratch 12) (pure (1000 :: Int))) >>= uncurry (writeArray v_multiplier)
              liftIO $ (liftA2 (+) (readArray scratch 8) (pure (1 :: Int))) >>= writeArray scratch 8
              ifIO (liftA2 (>) (readArray scratch 8) (readArray scratch 9)) (do
                liftIO $ (readArray scratch 8) >>= writeArray scratch 9
                pure ()) (do
                pure ())
              pure ()) (do
              ifIO (liftA2 (==) (readArray scratch 12) (pure (0 :: Int))) (do
                liftIO $ (liftA2 (-) (readArray scratch 8) (pure (1 :: Int))) >>= writeArray scratch 8
                liftIO $ (liftA2 (*) (((readArray scratch 8) >>= readArray v_costs)) (((readArray scratch 8) >>= readArray v_multiplier))) >>= writeArray scratch 13
                liftIO $ (liftA2 (*) (((readArray scratch 8) >>= readArray v_leaves)) (((readArray scratch 8) >>= readArray v_multiplier))) >>= writeArray scratch 14
                ifIO (liftA2 (==) (readArray scratch 8) (pure (0 :: Int))) (do
                  liftIO $ (liftA2 (+) (readArray scratch 10) (readArray scratch 13)) >>= writeArray scratch 10
                  liftIO $ (liftA2 (+) (readArray scratch 11) (readArray scratch 14)) >>= writeArray scratch 11
                  liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 13) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
                  liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 14) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
                  pure ()) (do
                  liftIO $ liftA2 (,) (liftA2 (-) (readArray scratch 8) (pure (1 :: Int))) (liftA2 (+) (((liftA2 (-) (readArray scratch 8) (pure (1 :: Int))) >>= readArray v_costs)) (readArray scratch 13)) >>= uncurry (writeArray v_costs)
                  liftIO $ liftA2 (,) (liftA2 (-) (readArray scratch 8) (pure (1 :: Int))) (liftA2 (+) (((liftA2 (-) (readArray scratch 8) (pure (1 :: Int))) >>= readArray v_leaves)) (readArray scratch 14)) >>= uncurry (writeArray v_leaves)
                  pure ())
                pure ()) (do
                liftIO $ liftA2 (,) (liftA2 (-) (readArray scratch 8) (pure (1 :: Int))) (liftA2 (+) (((liftA2 (-) (readArray scratch 8) (pure (1 :: Int))) >>= readArray v_costs)) (readArray scratch 12)) >>= uncurry (writeArray v_costs)
                liftIO $ liftA2 (,) (liftA2 (-) (readArray scratch 8) (pure (1 :: Int))) (liftA2 (+) (((liftA2 (-) (readArray scratch 8) (pure (1 :: Int))) >>= readArray v_leaves)) (pure (1 :: Int))) >>= uncurry (writeArray v_leaves)
                pure ())
              pure ())
            liftIO $ (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) >>= writeArray scratch 7
            pure ()
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (liftA2 rem (readArray scratch 10) (pure (16777213 :: Int))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 11) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 9) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
