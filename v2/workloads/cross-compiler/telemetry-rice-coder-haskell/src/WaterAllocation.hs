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
  scratch <- newArray (0, 18) 0 :: IO (IOUArray Int Int)
  v_readings <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  v_residuals <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  v_packet <- newArray (0, 32767) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (24 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          liftIO $ (pure (1024 :: Int)) >>= writeArray scratch 3
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
          whileIO (liftA2 (<) (readArray scratch 4) (pure (1536 :: Int))) $ do
            liftIO $ (liftA2 (+) (liftA2 (+) (pure (960 :: Int)) (liftA2 (*) (liftA2 quot (readArray scratch 4) (pure (48 :: Int))) (pure (7 :: Int)))) (liftA2 (*) (liftA2 rem (readArray scratch 4) (pure (48 :: Int))) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (readArray scratch 1) (liftA2 quot (readArray scratch 4) (pure (193 :: Int)))) (pure (5 :: Int)))))) >>= writeArray scratch 5
            liftIO $ (liftA2 (+) (readArray scratch 5) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (11 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int)))) (liftA2 (+) (pure (3 :: Int)) (liftA2 rem (liftA2 quot (readArray scratch 4) (pure (128 :: Int))) (pure (17 :: Int)))))) >>= writeArray scratch 5
            liftIO $ (liftA2 (-) (readArray scratch 5) (readArray scratch 3)) >>= writeArray scratch 6
            liftIO $ (liftA2 (*) (pure (2 :: Int)) (readArray scratch 6)) >>= writeArray scratch 7
            ifIO (liftA2 (<) (readArray scratch 6) (pure (0 :: Int))) (do
              liftIO $ (liftA2 (-) (liftA2 (-) (pure (0 :: Int)) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 6))) (pure (1 :: Int))) >>= writeArray scratch 7
              pure ()) (do
              pure ())
            liftIO $ liftA2 (,) (readArray scratch 4) (readArray scratch 5) >>= uncurry (writeArray v_readings)
            liftIO $ liftA2 (,) (readArray scratch 4) (readArray scratch 7) >>= uncurry (writeArray v_residuals)
            liftIO $ (readArray scratch 5) >>= writeArray scratch 3
            liftIO $ (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
          whileIO (liftA2 (<) (readArray scratch 8) (pure (1536 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
            liftIO $ (readArray scratch 8) >>= writeArray scratch 4
            whileIO (liftA2 (<) (readArray scratch 4) (liftA2 (+) (readArray scratch 8) (pure (48 :: Int)))) $ do
              liftIO $ (liftA2 (+) (readArray scratch 9) (((readArray scratch 4) >>= readArray v_residuals))) >>= writeArray scratch 9
              liftIO $ (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
              pure ()
            liftIO $ (pure (1 :: Int)) >>= writeArray scratch 10
            whileIO (liftA2 (<) (liftA2 (*) (readArray scratch 10) (pure (96 :: Int))) (readArray scratch 9)) $ do
              liftIO $ (liftA2 (*) (readArray scratch 10) (pure (2 :: Int))) >>= writeArray scratch 10
              pure ()
            liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 10) >>= uncurry (writeArray v_packet)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            liftIO $ (readArray scratch 8) >>= writeArray scratch 4
            whileIO (liftA2 (<) (readArray scratch 4) (liftA2 (+) (readArray scratch 8) (pure (48 :: Int)))) $ do
              liftIO $ (((readArray scratch 4) >>= readArray v_residuals)) >>= writeArray scratch 11
              liftIO $ (liftA2 quot (readArray scratch 11) (readArray scratch 10)) >>= writeArray scratch 12
              whileIO (liftA2 (>) (readArray scratch 12) (pure (0 :: Int))) $ do
                liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_packet)
                liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
                liftIO $ (liftA2 (-) (readArray scratch 12) (pure (1 :: Int))) >>= writeArray scratch 12
                pure ()
              liftIO $ liftA2 (,) (readArray scratch 2) (pure (1 :: Int)) >>= uncurry (writeArray v_packet)
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
              liftIO $ (liftA2 rem (readArray scratch 11) (readArray scratch 10)) >>= writeArray scratch 13
              liftIO $ (pure (1 :: Int)) >>= writeArray scratch 14
              whileIO (liftA2 (<) (readArray scratch 14) (readArray scratch 10)) $ do
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 rem (liftA2 quot (readArray scratch 13) (readArray scratch 14)) (pure (2 :: Int))) >>= uncurry (writeArray v_packet)
                liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
                liftIO $ (liftA2 (*) (readArray scratch 14) (pure (2 :: Int))) >>= writeArray scratch 14
                pure ()
              liftIO $ (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 8) (pure (48 :: Int))) >>= writeArray scratch 8
            pure ()
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 2) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (pure (1024 :: Int)) >>= writeArray scratch 3
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
          whileIO (liftA2 (<) (readArray scratch 8) (pure (1536 :: Int))) $ do
            liftIO $ (((readArray scratch 2) >>= readArray v_packet)) >>= writeArray scratch 15
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            liftIO $ (readArray scratch 8) >>= writeArray scratch 4
            whileIO (liftA2 (<) (readArray scratch 4) (liftA2 (+) (readArray scratch 8) (pure (48 :: Int)))) $ do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 16
              whileIO (liftA2 (==) (((readArray scratch 2) >>= readArray v_packet)) (pure (0 :: Int))) $ do
                liftIO $ (liftA2 (+) (readArray scratch 16) (readArray scratch 15)) >>= writeArray scratch 16
                liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
                pure ()
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
              liftIO $ (pure (1 :: Int)) >>= writeArray scratch 17
              whileIO (liftA2 (<) (readArray scratch 17) (readArray scratch 15)) $ do
                liftIO $ (liftA2 (+) (readArray scratch 16) (liftA2 (*) (readArray scratch 17) (((readArray scratch 2) >>= readArray v_packet)))) >>= writeArray scratch 16
                liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
                liftIO $ (liftA2 (*) (readArray scratch 17) (pure (2 :: Int))) >>= writeArray scratch 17
                pure ()
              liftIO $ (liftA2 quot (readArray scratch 16) (pure (2 :: Int))) >>= writeArray scratch 18
              ifIO (liftA2 (>) (liftA2 rem (readArray scratch 16) (pure (2 :: Int))) (pure (0 :: Int))) (do
                liftIO $ (liftA2 (-) (liftA2 (-) (pure (0 :: Int)) (readArray scratch 18)) (pure (1 :: Int))) >>= writeArray scratch 18
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 3) (readArray scratch 18)) >>= writeArray scratch 3
              liftIO $ (((readArray scratch 0) >>= \arg_0 -> (liftA2 (+) (readArray scratch 3) (((readArray scratch 4) >>= readArray v_readings))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
              liftIO $ (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 8) (pure (48 :: Int))) >>= writeArray scratch 8
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
