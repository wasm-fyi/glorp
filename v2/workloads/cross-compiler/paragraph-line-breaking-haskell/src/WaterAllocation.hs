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
  scratch <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  v_word_width <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  v_break_fee <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  v_plan_cost <- newArray (0, 384) 0 :: IO (IOUArray Int Int)
  v_line_stop <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (40 :: Int))) $ do
          liftIO $ (liftA2 (+) (pure (300 :: Int)) (liftA2 rem (liftA2 (*) (readArray scratch 1) (pure (47 :: Int))) (pure (85 :: Int)))) >>= writeArray scratch 2
          liftIO $ (liftA2 (+) (pure (92 :: Int)) (liftA2 rem (readArray scratch 1) (pure (41 :: Int)))) >>= writeArray scratch 3
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
          whileIO (liftA2 (<) (readArray scratch 4) (readArray scratch 2)) $ do
            liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 (+) (pure (2 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 4) (pure (11 :: Int))) (pure (19 :: Int)))) (pure (19 :: Int)))) >>= uncurry (writeArray v_word_width)
            liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (19 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (17 :: Int)))) (pure (79 :: Int))) >>= uncurry (writeArray v_break_fee)
            liftIO $ (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
            pure ()
          liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_plan_cost)
          liftIO $ (readArray scratch 2) >>= writeArray scratch 4
          whileIO (liftA2 (>) (readArray scratch 4) (pure (0 :: Int))) $ do
            liftIO $ (liftA2 (-) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
            liftIO $ (pure (100000000 :: Int)) >>= writeArray scratch 6
            liftIO $ (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 7
            liftIO $ (readArray scratch 4) >>= writeArray scratch 8
            whileIO (((liftA2 (<) (readArray scratch 8) (readArray scratch 2)) >>= \pass -> if pass then (liftA2 (<=) (readArray scratch 5) (readArray scratch 3)) else pure False)) $ do
              liftIO $ (liftA2 (+) (readArray scratch 5) (((readArray scratch 8) >>= readArray v_word_width))) >>= writeArray scratch 5
              ifIO (liftA2 (<=) (readArray scratch 5) (readArray scratch 3)) (do
                liftIO $ (liftA2 (-) (readArray scratch 3) (readArray scratch 5)) >>= writeArray scratch 9
                liftIO $ (((liftA2 (+) (readArray scratch 8) (pure (1 :: Int))) >>= readArray v_plan_cost)) >>= writeArray scratch 10
                ifIO (liftA2 (<) (liftA2 (+) (readArray scratch 8) (pure (1 :: Int))) (readArray scratch 2)) (do
                  liftIO $ (liftA2 (+) (liftA2 (+) (readArray scratch 10) (liftA2 (*) (liftA2 (*) (readArray scratch 9) (readArray scratch 9)) (readArray scratch 9))) (((readArray scratch 8) >>= readArray v_break_fee))) >>= writeArray scratch 10
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (<) (readArray scratch 10) (readArray scratch 6)) (do
                  liftIO $ (readArray scratch 10) >>= writeArray scratch 6
                  liftIO $ (liftA2 (+) (readArray scratch 8) (pure (1 :: Int))) >>= writeArray scratch 7
                  pure ()) (do
                  pure ())
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 5) (pure (2 :: Int))) >>= writeArray scratch 5
              liftIO $ (liftA2 (+) (readArray scratch 8) (pure (1 :: Int))) >>= writeArray scratch 8
              pure ()
            liftIO $ liftA2 (,) (readArray scratch 4) (readArray scratch 6) >>= uncurry (writeArray v_plan_cost)
            liftIO $ liftA2 (,) (readArray scratch 4) (readArray scratch 7) >>= uncurry (writeArray v_line_stop)
            pure ()
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (((pure (0 :: Int)) >>= readArray v_plan_cost)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
          whileIO (liftA2 (<) (readArray scratch 4) (readArray scratch 2)) $ do
            liftIO $ (((readArray scratch 4) >>= readArray v_line_stop)) >>= writeArray scratch 11
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (liftA2 (-) (readArray scratch 11) (readArray scratch 4)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (readArray scratch 11) >>= writeArray scratch 4
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
