{-# LANGUAGE ForeignFunctionInterface #-}

module WaterAllocation where

import Control.Applicative (liftA2)
import Control.Monad (void, when)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Except (runExceptT, throwE)
import Data.Array.IO (IOUArray, newArray, readArray, writeArray)
import Data.IORef
import Data.Word (Word32)

foreign export ccall benchmark :: IO Word32
benchmark :: IO Word32
benchmark = fmap fromIntegral runApplication

runApplication :: IO Int
runApplication = do
  v_window <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
  v_histogram <- newArray (0, 255) 0 :: IO (IOUArray Int Int)
  v_buckets <- newArray (0, 15) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_channel <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_channel) (pure (28 :: Int))) $ do
          v_value <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_value) (pure (256 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_value) (pure (0 :: Int)) >>= uncurry (writeArray v_histogram)
            liftIO $ (liftA2 (+) (readIORef v_value) (pure (1 :: Int))) >>= writeIORef v_value
          v_group <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_group) (pure (16 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_group) (pure (0 :: Int)) >>= uncurry (writeArray v_buckets)
            liftIO $ (liftA2 (+) (readIORef v_group) (pure (1 :: Int))) >>= writeIORef v_group
          v_sample <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_corrected <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_sample) (pure (4096 :: Int))) $ do
            v_center <- liftIO ((liftA2 (+) (pure (80 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (liftA2 quot (readIORef v_sample) (pure (17 :: Int))) (pure (19 :: Int))) (liftA2 (*) (readIORef v_channel) (pure (17 :: Int)))) (pure (95 :: Int)))) >>= newIORef)
            v_reading <- liftIO ((liftA2 (-) (liftA2 (+) (readIORef v_center) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_sample) (pure (97 :: Int))) (liftA2 (*) (readIORef v_channel) (pure (73 :: Int)))) (pure (37 :: Int)))) (pure (18 :: Int))) >>= newIORef)
            whenIO (liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_sample) (pure (53 :: Int))) (liftA2 (*) (readIORef v_channel) (pure (47 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_sample) (pure (13 :: Int))) (pure (19 :: Int)))) (pure (83 :: Int))) (pure (6 :: Int))) $ do
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_sample) (pure (97 :: Int))) (liftA2 (*) (readIORef v_channel) (pure (19 :: Int)))) (pure (256 :: Int))) >>= writeIORef v_reading
            v_cursor <- liftIO ((liftA2 rem (readIORef v_sample) (pure (128 :: Int))) >>= newIORef)
            v_count <- liftIO ((liftA2 (+) (readIORef v_sample) (pure (1 :: Int))) >>= newIORef)
            whenIO (liftA2 (>=) (readIORef v_sample) (pure (128 :: Int))) $ do
              v_dropped <- liftIO ((((readIORef v_cursor) >>= readArray v_window)) >>= newIORef)
              liftIO $ liftA2 (,) (readIORef v_dropped) (liftA2 (-) (((readIORef v_dropped) >>= readArray v_histogram)) (pure (1 :: Int))) >>= uncurry (writeArray v_histogram)
              liftIO $ (liftA2 quot (readIORef v_dropped) (pure (16 :: Int))) >>= writeIORef v_group
              liftIO $ liftA2 (,) (readIORef v_group) (liftA2 (-) (((readIORef v_group) >>= readArray v_buckets)) (pure (1 :: Int))) >>= uncurry (writeArray v_buckets)
              liftIO $ (pure (128 :: Int)) >>= writeIORef v_count
            liftIO $ liftA2 (,) (readIORef v_cursor) (readIORef v_reading) >>= uncurry (writeArray v_window)
            liftIO $ liftA2 (,) (readIORef v_reading) (liftA2 (+) (((readIORef v_reading) >>= readArray v_histogram)) (pure (1 :: Int))) >>= uncurry (writeArray v_histogram)
            liftIO $ (liftA2 quot (readIORef v_reading) (pure (16 :: Int))) >>= writeIORef v_group
            liftIO $ liftA2 (,) (readIORef v_group) (liftA2 (+) (((readIORef v_group) >>= readArray v_buckets)) (pure (1 :: Int))) >>= uncurry (writeArray v_buckets)
            v_rank <- liftIO ((liftA2 quot (liftA2 (+) (readIORef v_count) (pure (1 :: Int))) (pure (2 :: Int))) >>= newIORef)
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_group
            whileIO (liftA2 (>) (readIORef v_rank) (((readIORef v_group) >>= readArray v_buckets))) $ do
              liftIO $ (liftA2 (-) (readIORef v_rank) (((readIORef v_group) >>= readArray v_buckets))) >>= writeIORef v_rank
              liftIO $ (liftA2 (+) (readIORef v_group) (pure (1 :: Int))) >>= writeIORef v_group
            v_median <- liftIO ((liftA2 (*) (pure (16 :: Int)) (readIORef v_group)) >>= newIORef)
            whileIO (liftA2 (>) (readIORef v_rank) (((readIORef v_median) >>= readArray v_histogram))) $ do
              liftIO $ (liftA2 (-) (readIORef v_rank) (((readIORef v_median) >>= readArray v_histogram))) >>= writeIORef v_rank
              liftIO $ (liftA2 (+) (readIORef v_median) (pure (1 :: Int))) >>= writeIORef v_median
            v_diff <- liftIO ((liftA2 (-) (readIORef v_reading) (readIORef v_median)) >>= newIORef)
            whenIO (liftA2 (<) (readIORef v_diff) (pure (0 :: Int))) $ do
              liftIO $ (liftA2 (-) (pure (0 :: Int)) (readIORef v_diff)) >>= writeIORef v_diff
            whenIO (liftA2 (>) (readIORef v_diff) (liftA2 (+) (pure (43 :: Int)) (liftA2 rem (readIORef v_channel) (pure (11 :: Int))))) $ do
              liftIO $ (liftA2 (+) (readIORef v_corrected) (pure (1 :: Int))) >>= writeIORef v_corrected
              liftIO $ (readIORef v_median) >>= writeIORef v_reading
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_reading) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_sample) (pure (1 :: Int))) >>= writeIORef v_sample
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_corrected) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (liftA2 (+) (readIORef v_channel) (pure (1 :: Int))) >>= writeIORef v_channel
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
