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
  v_recent <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  v_exact <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
  v_hashed <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_site <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_site) (pure (30 :: Int))) $ do
          v_pos <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_pos) (pure (1024 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_pos) (pure (0 :: Int)) >>= uncurry (writeArray v_hashed)
            liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_pos
          whileIO (liftA2 (<) (readIORef v_pos) (pure (4096 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_pos) (pure (0 :: Int)) >>= uncurry (writeArray v_exact)
            liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
          v_packet <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_predicted <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_duplicate <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_false_positive <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_packet) (pure (8192 :: Int))) $ do
            v_slot <- liftIO ((liftA2 rem (readIORef v_packet) (pure (384 :: Int))) >>= newIORef)
            whenIO (liftA2 (>=) (readIORef v_packet) (pure (384 :: Int))) $ do
              v_previous_id <- liftIO ((((readIORef v_slot) >>= readArray v_recent)) >>= newIORef)
              v_a <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_previous_id) (pure (73 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_previous_id) (pure (13 :: Int))) (pure (31 :: Int)))) (liftA2 (*) (readIORef v_site) (pure (29 :: Int)))) (pure (1024 :: Int))) >>= newIORef)
              v_b <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_previous_id) (pure (19 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_previous_id) (pure (31 :: Int))) (pure (47 :: Int)))) (liftA2 (*) (readIORef v_site) (pure (17 :: Int)))) (pure (1024 :: Int))) >>= newIORef)
              v_c <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_previous_id) (pure (47 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_previous_id) (pure (11 :: Int))) (pure (73 :: Int)))) (liftA2 (*) (readIORef v_site) (pure (13 :: Int)))) (pure (1024 :: Int))) >>= newIORef)
              liftIO $ liftA2 (,) (readIORef v_a) (liftA2 (-) (((readIORef v_a) >>= readArray v_hashed)) (pure (1 :: Int))) >>= uncurry (writeArray v_hashed)
              liftIO $ liftA2 (,) (readIORef v_b) (liftA2 (-) (((readIORef v_b) >>= readArray v_hashed)) (pure (1 :: Int))) >>= uncurry (writeArray v_hashed)
              liftIO $ liftA2 (,) (readIORef v_c) (liftA2 (-) (((readIORef v_c) >>= readArray v_hashed)) (pure (1 :: Int))) >>= uncurry (writeArray v_hashed)
              liftIO $ liftA2 (,) (readIORef v_previous_id) (liftA2 (-) (((readIORef v_previous_id) >>= readArray v_exact)) (pure (1 :: Int))) >>= uncurry (writeArray v_exact)
            v_device_id <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_packet) (pure (193 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_packet) (pure (17 :: Int))) (pure (71 :: Int)))) (liftA2 (*) (readIORef v_site) (pure (83 :: Int)))) (pure (4096 :: Int))) >>= newIORef)
            whenIO (liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_packet) (pure (71 :: Int))) (liftA2 (*) (readIORef v_site) (pure (29 :: Int)))) (pure (83 :: Int))) (pure (34 :: Int))) $ do
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_packet) (pure (53 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_packet) (pure (23 :: Int))) (pure (71 :: Int)))) (liftA2 (*) (readIORef v_site) (pure (17 :: Int)))) (pure (384 :: Int))) >>= writeIORef v_device_id
            v_a <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_device_id) (pure (73 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_device_id) (pure (13 :: Int))) (pure (31 :: Int)))) (liftA2 (*) (readIORef v_site) (pure (29 :: Int)))) (pure (1024 :: Int))) >>= newIORef)
            v_b <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_device_id) (pure (19 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_device_id) (pure (31 :: Int))) (pure (47 :: Int)))) (liftA2 (*) (readIORef v_site) (pure (17 :: Int)))) (pure (1024 :: Int))) >>= newIORef)
            v_c <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_device_id) (pure (47 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_device_id) (pure (11 :: Int))) (pure (73 :: Int)))) (liftA2 (*) (readIORef v_site) (pure (13 :: Int)))) (pure (1024 :: Int))) >>= newIORef)
            whenIO (((liftA2 (>) (((readIORef v_a) >>= readArray v_hashed)) (pure (0 :: Int))) >>= \pass -> if pass then (((liftA2 (>) (((readIORef v_b) >>= readArray v_hashed)) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>) (((readIORef v_c) >>= readArray v_hashed)) (pure (0 :: Int))) else pure False)) else pure False)) $ do
              liftIO $ (liftA2 (+) (readIORef v_predicted) (pure (1 :: Int))) >>= writeIORef v_predicted
              whenIO (liftA2 (==) (((readIORef v_device_id) >>= readArray v_exact)) (pure (0 :: Int))) $ do
                liftIO $ (liftA2 (+) (readIORef v_false_positive) (pure (1 :: Int))) >>= writeIORef v_false_positive
            whenIO (liftA2 (>) (((readIORef v_device_id) >>= readArray v_exact)) (pure (0 :: Int))) $ do
              liftIO $ (liftA2 (+) (readIORef v_duplicate) (pure (1 :: Int))) >>= writeIORef v_duplicate
            liftIO $ liftA2 (,) (readIORef v_a) (liftA2 (+) (((readIORef v_a) >>= readArray v_hashed)) (pure (1 :: Int))) >>= uncurry (writeArray v_hashed)
            liftIO $ liftA2 (,) (readIORef v_b) (liftA2 (+) (((readIORef v_b) >>= readArray v_hashed)) (pure (1 :: Int))) >>= uncurry (writeArray v_hashed)
            liftIO $ liftA2 (,) (readIORef v_c) (liftA2 (+) (((readIORef v_c) >>= readArray v_hashed)) (pure (1 :: Int))) >>= uncurry (writeArray v_hashed)
            liftIO $ liftA2 (,) (readIORef v_device_id) (liftA2 (+) (((readIORef v_device_id) >>= readArray v_exact)) (pure (1 :: Int))) >>= uncurry (writeArray v_exact)
            liftIO $ liftA2 (,) (readIORef v_slot) (readIORef v_device_id) >>= uncurry (writeArray v_recent)
            whenIO (liftA2 (==) (liftA2 rem (readIORef v_packet) (pure (67 :: Int))) (pure (0 :: Int))) $ do
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_predicted) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_duplicate) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_false_positive) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_packet) (pure (1 :: Int))) >>= writeIORef v_packet
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_predicted) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_duplicate) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_false_positive) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (liftA2 (+) (readIORef v_site) (pure (1 :: Int))) >>= writeIORef v_site
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
