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
  v_spectral <- newArray (0, 575) 0 :: IO (IOUArray Int Int)
  v_prefix_sum <- newArray (0, 576) 0 :: IO (IOUArray Int Int)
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
          whileIO (liftA2 (<) (readArray scratch 2) (pure (70 :: Int))) $ do
            liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray v_prefix_sum)
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
            whileIO (liftA2 (<) (readArray scratch 3) (pure (576 :: Int))) $ do
              liftIO $ (liftA2 (+) (pure (12 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (131 :: Int))) (liftA2 (*) (readArray scratch 2) (pure (71 :: Int)))) (liftA2 (*) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (17 :: Int))) (readArray scratch 1)) (pure (13 :: Int)))) (pure (83 :: Int)))) >>= writeArray scratch 4
              liftIO $ (liftA2 (+) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (29 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (43 :: Int)))) (pure (539 :: Int))) (pure (15 :: Int))) >>= writeArray scratch 5
              liftIO $ (liftA2 (-) (readArray scratch 3) (readArray scratch 5)) >>= writeArray scratch 6
              ifIO (liftA2 (<) (readArray scratch 6) (pure (0 :: Int))) (do
                liftIO $ (liftA2 (-) (pure (0 :: Int)) (readArray scratch 6)) >>= writeArray scratch 6
                pure ()) (do
                pure ())
              ifIO (liftA2 (<) (readArray scratch 6) (pure (8 :: Int))) (do
                liftIO $ (liftA2 (-) (liftA2 (+) (readArray scratch 4) (pure (340 :: Int))) (liftA2 (*) (readArray scratch 6) (pure (26 :: Int)))) >>= writeArray scratch 4
                pure ()) (do
                pure ())
              ifIO (liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (19 :: Int))) (liftA2 (*) (readArray scratch 2) (pure (17 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (pure (113 :: Int))) (pure (3 :: Int))) (do
                liftIO $ (liftA2 (+) (readArray scratch 4) (pure (72 :: Int))) >>= writeArray scratch 4
                pure ()) (do
                pure ())
              liftIO $ liftA2 (,) (readArray scratch 3) (readArray scratch 4) >>= uncurry (writeArray v_spectral)
              liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) (liftA2 (+) (((readArray scratch 3) >>= readArray v_prefix_sum)) (readArray scratch 4)) >>= uncurry (writeArray v_prefix_sum)
              liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
              pure ()
            liftIO $ (pure (15 :: Int)) >>= writeArray scratch 3
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
            whileIO (liftA2 (<) (readArray scratch 3) (pure (561 :: Int))) $ do
              liftIO $ (liftA2 (-) (((liftA2 (-) (readArray scratch 3) (pure (2 :: Int))) >>= readArray v_prefix_sum)) (((liftA2 (-) (readArray scratch 3) (pure (15 :: Int))) >>= readArray v_prefix_sum))) >>= writeArray scratch 10
              liftIO $ (liftA2 (-) (liftA2 (+) (readArray scratch 10) (((liftA2 (+) (readArray scratch 3) (pure (16 :: Int))) >>= readArray v_prefix_sum))) (((liftA2 (+) (readArray scratch 3) (pure (3 :: Int))) >>= readArray v_prefix_sum))) >>= writeArray scratch 10
              liftIO $ (((readArray scratch 3) >>= readArray v_spectral)) >>= writeArray scratch 11
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
              ifIO (liftA2 (>) (liftA2 (*) (readArray scratch 11) (pure (26 :: Int))) (liftA2 (*) (readArray scratch 10) (pure (3 :: Int)))) (do
                liftIO $ (pure (1 :: Int)) >>= writeArray scratch 12
                ifIO (((liftA2 (==) (readArray scratch 7) (pure (0 :: Int))) >>= \pass -> if pass then pure True else (liftA2 (>) (readArray scratch 11) (readArray scratch 9)))) (do
                  liftIO $ (readArray scratch 3) >>= writeArray scratch 8
                  liftIO $ (readArray scratch 11) >>= writeArray scratch 9
                  pure ()) (do
                  pure ())
                liftIO $ (pure (1 :: Int)) >>= writeArray scratch 7
                pure ()) (do
                pure ())
              ifIO (((liftA2 (==) (readArray scratch 12) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (==) (readArray scratch 7) (pure (1 :: Int))) else pure False)) (do
                liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 8) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
                liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 9) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
              pure ()
            ifIO (liftA2 (==) (readArray scratch 7) (pure (1 :: Int))) (do
              liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 8) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
              liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 9) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
              pure ()) (do
              pure ())
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 2) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
