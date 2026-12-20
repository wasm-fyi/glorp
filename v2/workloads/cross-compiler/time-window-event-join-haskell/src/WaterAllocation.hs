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
  scratch <- newArray (0, 12) 0 :: IO (IOUArray Int Int)
  v_timestamps <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_codes <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_amounts <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_active <- newArray (0, 95) 0 :: IO (IOUArray Int Int)
  v_total_value <- newArray (0, 95) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (35 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (96 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_active)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_total_value)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
          whileIO (liftA2 (<) (readArray scratch 4) (pure (3072 :: Int))) $ do
            liftIO $ (liftA2 (+) (readArray scratch 3) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (17 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (23 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 4) (pure (19 :: Int))) (pure (31 :: Int)))) (pure (9 :: Int)))) >>= writeArray scratch 3
            liftIO $ liftA2 (,) (readArray scratch 4) (readArray scratch 3) >>= uncurry (writeArray v_timestamps)
            liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (119 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (61 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 4) (pure (13 :: Int))) (pure (31 :: Int)))) (pure (96 :: Int))) >>= uncurry (writeArray v_codes)
            liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 (+) (pure (2 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (97 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (23 :: Int)))) (pure (193 :: Int)))) >>= uncurry (writeArray v_amounts)
            liftIO $ (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
          whileIO (liftA2 (<) (readArray scratch 8) (pure (2048 :: Int))) $ do
            liftIO $ (liftA2 (+) (readArray scratch 7) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 8) (pure (29 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (47 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 8) (pure (17 :: Int))) (pure (13 :: Int)))) (pure (13 :: Int)))) >>= writeArray scratch 7
            liftIO $ (liftA2 (+) (readArray scratch 7) (pure (15 :: Int))) >>= writeArray scratch 9
            liftIO $ (liftA2 (-) (readArray scratch 7) (pure (35 :: Int))) >>= writeArray scratch 10
            liftIO $ (pure (1 :: Int)) >>= writeArray scratch 11
            whileIO (((liftA2 (<) (readArray scratch 6) (pure (3072 :: Int))) >>= \pass -> if pass then (liftA2 (>) (readArray scratch 11) (pure (0 :: Int))) else pure False)) $ do
              ifIO (liftA2 (<=) (((readArray scratch 6) >>= readArray v_timestamps)) (readArray scratch 9)) (do
                liftIO $ (((readArray scratch 6) >>= readArray v_codes)) >>= writeArray scratch 2
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_active)) (pure (1 :: Int))) >>= uncurry (writeArray v_active)
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_total_value)) (((readArray scratch 6) >>= readArray v_amounts))) >>= uncurry (writeArray v_total_value)
                liftIO $ (liftA2 (+) (readArray scratch 6) (pure (1 :: Int))) >>= writeArray scratch 6
                pure ()) (do
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
                pure ())
              pure ()
            liftIO $ (pure (1 :: Int)) >>= writeArray scratch 12
            whileIO (((liftA2 (<) (readArray scratch 5) (readArray scratch 6)) >>= \pass -> if pass then (liftA2 (>) (readArray scratch 12) (pure (0 :: Int))) else pure False)) $ do
              ifIO (liftA2 (<) (((readArray scratch 5) >>= readArray v_timestamps)) (readArray scratch 10)) (do
                liftIO $ (((readArray scratch 5) >>= readArray v_codes)) >>= writeArray scratch 2
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (-) (((readArray scratch 2) >>= readArray v_active)) (pure (1 :: Int))) >>= uncurry (writeArray v_active)
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (-) (((readArray scratch 2) >>= readArray v_total_value)) (((readArray scratch 5) >>= readArray v_amounts))) >>= uncurry (writeArray v_total_value)
                liftIO $ (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) >>= writeArray scratch 5
                pure ()) (do
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
                pure ())
              pure ()
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 8) (pure (71 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 8) (pure (9 :: Int))) (pure (41 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (131 :: Int)))) (pure (96 :: Int))) >>= writeArray scratch 2
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (((readArray scratch 2) >>= readArray v_active)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (((readArray scratch 2) >>= readArray v_total_value)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 8) (pure (1 :: Int))) >>= writeArray scratch 8
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
