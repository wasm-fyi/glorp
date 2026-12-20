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
  v_parcel_keys <- newArray (0, 2047) 0 :: IO (IOUArray Int Int)
  v_parcel_weights <- newArray (0, 2047) 0 :: IO (IOUArray Int Int)
  v_sorted_keys <- newArray (0, 2047) 0 :: IO (IOUArray Int Int)
  v_sorted_weights <- newArray (0, 2047) 0 :: IO (IOUArray Int Int)
  v_buckets <- newArray (0, 31) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_depot <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_depot) (pure (24 :: Int))) $ do
          v_i <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_i) (pure (2048 :: Int))) $ do
            v_destination <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_i) (readIORef v_i)) (liftA2 (*) (readIORef v_depot) (pure (13 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_i) (pure (19 :: Int))) (pure (17 :: Int)))) (pure (113 :: Int))) >>= newIORef)
            v_service <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_i) (pure (13 :: Int))) (liftA2 (*) (readIORef v_depot) (pure (7 :: Int)))) (liftA2 quot (readIORef v_i) (pure (37 :: Int)))) (pure (6 :: Int))) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_i) (liftA2 (+) (liftA2 (*) (pure (128 :: Int)) (readIORef v_service)) (readIORef v_destination)) >>= uncurry (writeArray v_parcel_keys)
            liftIO $ liftA2 (,) (readIORef v_i) (liftA2 (+) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_i) (pure (31 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_i) (pure (13 :: Int))) (pure (17 :: Int)))) (liftA2 (*) (readIORef v_depot) (pure (13 :: Int)))) (pure (983 :: Int))) (pure (17 :: Int))) >>= uncurry (writeArray v_parcel_weights)
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
          v_radix <- liftIO ((pure (1 :: Int)) >>= newIORef)
          whileIO (liftA2 (<=) (readIORef v_radix) (pure (32 :: Int))) $ do
            v_bucket <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_bucket) (pure (32 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_bucket) (pure (0 :: Int)) >>= uncurry (writeArray v_buckets)
              liftIO $ (liftA2 (+) (readIORef v_bucket) (pure (1 :: Int))) >>= writeIORef v_bucket
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
            whileIO (liftA2 (<) (readIORef v_i) (pure (2048 :: Int))) $ do
              v_pass_key <- liftIO ((((readIORef v_i) >>= readArray v_parcel_keys)) >>= newIORef)
              liftIO $ (liftA2 rem (liftA2 quot (readIORef v_pass_key) (readIORef v_radix)) (pure (32 :: Int))) >>= writeIORef v_bucket
              liftIO $ liftA2 (,) (readIORef v_bucket) (liftA2 (+) (((readIORef v_bucket) >>= readArray v_buckets)) (pure (1 :: Int))) >>= uncurry (writeArray v_buckets)
              liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_bucket
            v_offset <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_bucket) (pure (32 :: Int))) $ do
              v_count <- liftIO ((((readIORef v_bucket) >>= readArray v_buckets)) >>= newIORef)
              liftIO $ liftA2 (,) (readIORef v_bucket) (readIORef v_offset) >>= uncurry (writeArray v_buckets)
              liftIO $ (liftA2 (+) (readIORef v_offset) (readIORef v_count)) >>= writeIORef v_offset
              liftIO $ (liftA2 (+) (readIORef v_bucket) (pure (1 :: Int))) >>= writeIORef v_bucket
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
            whileIO (liftA2 (<) (readIORef v_i) (pure (2048 :: Int))) $ do
              v_pass_key <- liftIO ((((readIORef v_i) >>= readArray v_parcel_keys)) >>= newIORef)
              liftIO $ (liftA2 rem (liftA2 quot (readIORef v_pass_key) (readIORef v_radix)) (pure (32 :: Int))) >>= writeIORef v_bucket
              liftIO $ (((readIORef v_bucket) >>= readArray v_buckets)) >>= writeIORef v_offset
              liftIO $ liftA2 (,) (readIORef v_offset) (((readIORef v_i) >>= readArray v_parcel_keys)) >>= uncurry (writeArray v_sorted_keys)
              liftIO $ liftA2 (,) (readIORef v_offset) (((readIORef v_i) >>= readArray v_parcel_weights)) >>= uncurry (writeArray v_sorted_weights)
              liftIO $ liftA2 (,) (readIORef v_bucket) (liftA2 (+) (readIORef v_offset) (pure (1 :: Int))) >>= uncurry (writeArray v_buckets)
              liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
            whileIO (liftA2 (<) (readIORef v_i) (pure (2048 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_i) (((readIORef v_i) >>= readArray v_sorted_keys)) >>= uncurry (writeArray v_parcel_keys)
              liftIO $ liftA2 (,) (readIORef v_i) (((readIORef v_i) >>= readArray v_sorted_weights)) >>= uncurry (writeArray v_parcel_weights)
              liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            liftIO $ (liftA2 (*) (readIORef v_radix) (pure (32 :: Int))) >>= writeIORef v_radix
          v_weight <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_prev <- liftIO ((((pure (0 :: Int)) >>= readArray v_parcel_keys)) >>= newIORef)
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
          whileIO (liftA2 (<) (readIORef v_i) (pure (2048 :: Int))) $ do
            v_key <- liftIO ((((readIORef v_i) >>= readArray v_parcel_keys)) >>= newIORef)
            whenIO (liftA2 (/=) (readIORef v_key) (readIORef v_prev)) $ do
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_prev) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_weight) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ (pure (0 :: Int)) >>= writeIORef v_weight
              liftIO $ (readIORef v_key) >>= writeIORef v_prev
            liftIO $ (liftA2 (+) (readIORef v_weight) (((readIORef v_i) >>= readArray v_parcel_weights))) >>= writeIORef v_weight
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_i) >>= readArray v_parcel_weights)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_prev) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_weight) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (liftA2 (+) (readIORef v_depot) (pure (1 :: Int))) >>= writeIORef v_depot
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
