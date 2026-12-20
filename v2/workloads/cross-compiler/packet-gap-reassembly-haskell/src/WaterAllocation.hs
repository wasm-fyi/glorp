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
  v_received <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
  v_payload_bytes <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
  v_burst_order <- newArray (0, 255) 0 :: IO (IOUArray Int Int)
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
          whileIO (liftA2 (<) (readArray scratch 2) (pure (4096 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_received)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_payload_bytes)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (256 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (73 :: Int)) (readArray scratch 3)) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int)))) (pure (256 :: Int))) >>= uncurry (writeArray v_burst_order)
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
          whileIO (liftA2 (<) (readArray scratch 3) (pure (256 :: Int))) $ do
            liftIO $ (((readArray scratch 3) >>= readArray v_burst_order)) >>= writeArray scratch 6
            liftIO $ (liftA2 (*) (readArray scratch 6) (pure (16 :: Int))) >>= writeArray scratch 7
            liftIO $ (liftA2 (+) (pure (16 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 6) (pure (17 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (pure (27 :: Int)))) >>= writeArray scratch 8
            ifIO (liftA2 (>) (liftA2 (+) (readArray scratch 7) (readArray scratch 8)) (pure (4096 :: Int))) (do
              liftIO $ (liftA2 (-) (pure (4096 :: Int)) (readArray scratch 7)) >>= writeArray scratch 8
              pure ()) (do
              pure ())
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
            whileIO (liftA2 (<) (readArray scratch 9) (readArray scratch 8)) $ do
              liftIO $ (liftA2 (+) (readArray scratch 7) (readArray scratch 9)) >>= writeArray scratch 2
              ifIO (liftA2 (==) (((readArray scratch 2) >>= readArray v_received)) (pure (1 :: Int))) (do
                liftIO $ (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) >>= writeArray scratch 5
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 2) (pure (1 :: Int)) >>= uncurry (writeArray v_received)
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (193 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (19 :: Int))) (pure (173 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (pure (251 :: Int))) >>= uncurry (writeArray v_payload_bytes)
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 9) (pure (1 :: Int))) >>= writeArray scratch 9
              pure ()
            liftIO $ (pure (1 :: Int)) >>= writeArray scratch 10
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
            whileIO (((liftA2 (<) (readArray scratch 4) (pure (4096 :: Int))) >>= \pass -> if pass then (liftA2 (>) (readArray scratch 10) (pure (0 :: Int))) else pure False)) $ do
              ifIO (liftA2 (==) (((readArray scratch 4) >>= readArray v_received)) (pure (1 :: Int))) (do
                liftIO $ (((readArray scratch 0) >>= \arg_0 -> (((readArray scratch 4) >>= readArray v_payload_bytes)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
                liftIO $ (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
                liftIO $ (liftA2 (+) (readArray scratch 11) (pure (1 :: Int))) >>= writeArray scratch 11
                pure ()) (do
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
                pure ())
              pure ()
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 11) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 4) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 5) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
