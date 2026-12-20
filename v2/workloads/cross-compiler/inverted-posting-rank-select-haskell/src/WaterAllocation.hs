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
  v_posting <- newArray (0, 6143) 0 :: IO (IOUArray Int Int)
  v_block_count <- newArray (0, 95) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (32 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 2) (pure (96 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_block_count)
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
            whileIO (liftA2 (<) (readArray scratch 4) (pure (64 :: Int))) $ do
              liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (64 :: Int))) (readArray scratch 4)) >>= writeArray scratch 5
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
              ifIO (liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 5) (pure (83 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 5) (pure (17 :: Int))) (pure (193 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (71 :: Int)))) (pure (109 :: Int))) (pure (37 :: Int))) (do
                liftIO $ (pure (1 :: Int)) >>= writeArray scratch 6
                pure ()) (do
                pure ())
              liftIO $ liftA2 (,) (readArray scratch 5) (readArray scratch 6) >>= uncurry (writeArray v_posting)
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_block_count)) (readArray scratch 6)) >>= uncurry (writeArray v_block_count)
              liftIO $ (liftA2 (+) (readArray scratch 3) (readArray scratch 6)) >>= writeArray scratch 3
              liftIO $ (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
          whileIO (liftA2 (<) (readArray scratch 7) (pure (3072 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 7) (pure (193 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 7) (pure (71 :: Int))) (pure (83 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (137 :: Int)))) (pure (6144 :: Int))) >>= writeArray scratch 8
            liftIO $ (liftA2 quot (readArray scratch 8) (pure (64 :: Int))) >>= writeArray scratch 2
            ifIO (liftA2 (==) (liftA2 rem (readArray scratch 7) (pure (4 :: Int))) (pure (1 :: Int))) (do
              liftIO $ (liftA2 (-) (pure (1 :: Int)) (liftA2 (*) (pure (2 :: Int)) (((readArray scratch 8) >>= readArray v_posting)))) >>= writeArray scratch 9
              liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 (-) (pure (1 :: Int)) (((readArray scratch 8) >>= readArray v_posting))) >>= uncurry (writeArray v_posting)
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_block_count)) (readArray scratch 9)) >>= uncurry (writeArray v_block_count)
              liftIO $ (liftA2 (+) (readArray scratch 3) (readArray scratch 9)) >>= writeArray scratch 3
              pure ()) (do
              ifIO (liftA2 (==) (liftA2 rem (readArray scratch 7) (pure (4 :: Int))) (pure (2 :: Int))) (do
                liftIO $ (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 7) (pure (181 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (173 :: Int)))) (readArray scratch 3))) >>= writeArray scratch 10
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
                liftIO $ (pure (1 :: Int)) >>= writeArray scratch 11
                whileIO (liftA2 (>) (readArray scratch 11) (pure (0 :: Int))) $ do
                  ifIO (liftA2 (>) (readArray scratch 10) (((readArray scratch 2) >>= readArray v_block_count))) (do
                    liftIO $ (liftA2 (-) (readArray scratch 10) (((readArray scratch 2) >>= readArray v_block_count))) >>= writeArray scratch 10
                    liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
                    pure ()) (do
                    liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
                    pure ())
                  pure ()
                liftIO $ (liftA2 (*) (readArray scratch 2) (pure (64 :: Int))) >>= writeArray scratch 8
                whileIO (liftA2 (>) (readArray scratch 10) (pure (0 :: Int))) $ do
                  liftIO $ (liftA2 (-) (readArray scratch 10) (((readArray scratch 8) >>= readArray v_posting))) >>= writeArray scratch 10
                  liftIO $ (liftA2 (+) (readArray scratch 8) (pure (1 :: Int))) >>= writeArray scratch 8
                  pure ()
                liftIO $ (((readArray scratch 0) >>= \arg_0 -> (liftA2 (-) (readArray scratch 8) (pure (1 :: Int))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
                pure ()) (do
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
                whileIO (liftA2 (<) (readArray scratch 12) (readArray scratch 2)) $ do
                  liftIO $ (liftA2 (+) (readArray scratch 13) (((readArray scratch 12) >>= readArray v_block_count))) >>= writeArray scratch 13
                  liftIO $ (liftA2 (+) (readArray scratch 12) (pure (1 :: Int))) >>= writeArray scratch 12
                  pure ()
                liftIO $ (liftA2 (*) (readArray scratch 2) (pure (64 :: Int))) >>= writeArray scratch 14
                whileIO (liftA2 (<) (readArray scratch 14) (readArray scratch 8)) $ do
                  liftIO $ (liftA2 (+) (readArray scratch 13) (((readArray scratch 14) >>= readArray v_posting))) >>= writeArray scratch 13
                  liftIO $ (liftA2 (+) (readArray scratch 14) (pure (1 :: Int))) >>= writeArray scratch 14
                  pure ()
                liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 13) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
                pure ())
              pure ())
            liftIO $ (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) >>= writeArray scratch 7
            pure ()
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 3) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
