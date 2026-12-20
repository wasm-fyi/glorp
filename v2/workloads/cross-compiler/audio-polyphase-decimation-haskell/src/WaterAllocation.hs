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
  v_signal_block <- newArray (0, 4127) 0 :: IO (IOUArray Int Int)
  v_filter_tap <- newArray (0, 31) 0 :: IO (IOUArray Int Int)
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
          whileIO (liftA2 (<) (readArray scratch 2) (pure (32 :: Int))) $ do
            liftIO $ (readArray scratch 2) >>= writeArray scratch 3
            ifIO (liftA2 (>=) (readArray scratch 2) (pure (16 :: Int))) (do
              liftIO $ (liftA2 (-) (pure (31 :: Int)) (readArray scratch 2)) >>= writeArray scratch 3
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (*) (readArray scratch 3) (liftA2 (+) (readArray scratch 3) (pure (1 :: Int)))) >>= writeArray scratch 4
            ifIO (((liftA2 (<) (liftA2 rem (readArray scratch 3) (pure (6 :: Int))) (pure (3 :: Int))) >>= \pass -> if pass then (liftA2 (<) (readArray scratch 3) (pure (12 :: Int))) else pure False)) (do
              liftIO $ (liftA2 (-) (pure (0 :: Int)) (readArray scratch 4)) >>= writeArray scratch 4
              pure ()) (do
              pure ())
            liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 4) >>= uncurry (writeArray v_filter_tap)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_signal_block)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
          whileIO (liftA2 (<) (readArray scratch 5) (pure (4096 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (*) (readArray scratch 5) (liftA2 (+) (pure (31 :: Int)) (liftA2 rem (readArray scratch 1) (pure (11 :: Int))))) (pure (1024 :: Int))) >>= writeArray scratch 6
            ifIO (liftA2 (>=) (readArray scratch 6) (pure (512 :: Int))) (do
              liftIO $ (liftA2 (-) (pure (1023 :: Int)) (readArray scratch 6)) >>= writeArray scratch 6
              pure ()) (do
              pure ())
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 5) (liftA2 (+) (pure (47 :: Int)) (liftA2 rem (readArray scratch 1) (pure (13 :: Int))))) (liftA2 (*) (liftA2 quot (readArray scratch 5) (pure (79 :: Int))) (pure (17 :: Int)))) (pure (576 :: Int))) >>= writeArray scratch 7
            ifIO (liftA2 (>=) (readArray scratch 7) (pure (288 :: Int))) (do
              liftIO $ (liftA2 (-) (pure (575 :: Int)) (readArray scratch 7)) >>= writeArray scratch 7
              pure ()) (do
              pure ())
            liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 5) (pure (32 :: Int))) (liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 (-) (readArray scratch 6) (pure (256 :: Int))) (pure (31 :: Int))) (liftA2 (*) (liftA2 (-) (readArray scratch 7) (pure (144 :: Int))) (pure (13 :: Int)))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 5) (pure (157 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (pure (89 :: Int)))) >>= uncurry (writeArray v_signal_block)
            liftIO $ (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) >>= writeArray scratch 5
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
          whileIO (liftA2 (<) (readArray scratch 8) (pure (4096 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
            whileIO (liftA2 (<) (readArray scratch 9) (pure (4 :: Int))) $ do
              liftIO $ (readArray scratch 9) >>= writeArray scratch 2
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
              whileIO (liftA2 (<) (readArray scratch 2) (pure (32 :: Int))) $ do
                liftIO $ (liftA2 (+) (readArray scratch 11) (liftA2 (*) (((readArray scratch 2) >>= readArray v_filter_tap)) (((liftA2 (-) (liftA2 (+) (readArray scratch 8) (pure (32 :: Int))) (readArray scratch 2)) >>= readArray v_signal_block)))) >>= writeArray scratch 11
                liftIO $ (liftA2 (+) (readArray scratch 2) (pure (4 :: Int))) >>= writeArray scratch 2
                pure ()
              liftIO $ (liftA2 (+) (readArray scratch 10) (readArray scratch 11)) >>= writeArray scratch 10
              liftIO $ (liftA2 (+) (readArray scratch 9) (pure (1 :: Int))) >>= writeArray scratch 9
              pure ()
            liftIO $ (liftA2 quot (readArray scratch 10) (pure (256 :: Int))) >>= writeArray scratch 12
            ifIO (liftA2 (>) (readArray scratch 12) (pure (16000 :: Int))) (do
              liftIO $ (liftA2 (-) (readArray scratch 12) (pure (16000 :: Int))) >>= writeArray scratch 13
              liftIO $ (liftA2 (+) (pure (16000 :: Int)) (liftA2 quot (readArray scratch 13) (pure (4 :: Int)))) >>= writeArray scratch 12
              pure ()) (do
              ifIO (liftA2 (<) (readArray scratch 12) (fmap negate (pure (16000 :: Int)))) (do
                liftIO $ (liftA2 (+) (readArray scratch 12) (pure (16000 :: Int))) >>= writeArray scratch 14
                liftIO $ (liftA2 (+) (fmap negate (pure (16000 :: Int))) (liftA2 quot (readArray scratch 14) (pure (4 :: Int)))) >>= writeArray scratch 12
                pure ()) (do
                pure ())
              pure ())
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (liftA2 (+) (readArray scratch 12) (pure (65536 :: Int))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 8) (pure (4 :: Int))) >>= writeArray scratch 8
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
