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
  scratch <- newArray (0, 7) 0 :: IO (IOUArray Int Int)
  v_occupied_until <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  v_train_runs <- newArray (0, 95) 0 :: IO (IOUArray Int Int)
  v_reservation <- newArray (0, 95) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (48 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (64 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_occupied_until)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (96 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (19 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int)))) (pure (37 :: Int))) >>= uncurry (writeArray v_train_runs)
            liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (29 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (5 :: Int)))) (pure (23 :: Int)))) >>= uncurry (writeArray v_reservation)
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (96 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (23 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (11 :: Int)))) (pure (61 :: Int))) >>= writeArray scratch 4
            liftIO $ (liftA2 (+) (((readArray scratch 3) >>= readArray v_train_runs)) (liftA2 quot (readArray scratch 3) (pure (7 :: Int)))) >>= writeArray scratch 5
            liftIO $ (liftA2 (+) (pure (2 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (13 :: Int))) (readArray scratch 1)) (pure (17 :: Int)))) >>= writeArray scratch 6
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
            whileIO (liftA2 (<) (readArray scratch 7) (readArray scratch 6)) $ do
              liftIO $ (liftA2 rem (liftA2 (+) (readArray scratch 4) (liftA2 (*) (readArray scratch 7) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (readArray scratch 3) (pure (4 :: Int)))))) (pure (64 :: Int))) >>= writeArray scratch 2
              ifIO (liftA2 (>) (((readArray scratch 2) >>= readArray v_occupied_until)) (readArray scratch 5)) (do
                liftIO $ (((readArray scratch 2) >>= readArray v_occupied_until)) >>= writeArray scratch 5
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) (liftA2 rem (((readArray scratch 3) >>= readArray v_reservation)) (pure (4 :: Int)))) >>= writeArray scratch 5
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (liftA2 (+) (readArray scratch 5) (pure (2 :: Int))) (((readArray scratch 3) >>= readArray v_reservation))) >>= uncurry (writeArray v_occupied_until)
              liftIO $ (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) >>= writeArray scratch 7
              pure ()
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 5) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (64 :: Int))) $ do
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (((readArray scratch 2) >>= readArray v_occupied_until)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
