{-# LANGUAGE ForeignFunctionInterface #-}

module WaterAllocation where

import Control.Applicative (liftA2)
import Control.Monad (void, when)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Except (runExceptT, throwE)
import Data.Array.IO (IOUArray, newArray, readArray, writeArray)
import Data.IORef
import Data.Word (Word32)
import System.Mem (performGC)

foreign export ccall benchmark :: IO Word32
benchmark :: IO Word32
benchmark = do
  result <- runApplication
  result `seq` performGC
  pure (fromIntegral result)

runApplication :: IO Int
runApplication = do
  v_head_at <- newArray (0, 512) 0 :: IO (IOUArray Int Int)
  v_next_event <- newArray (0, 1536) 0 :: IO (IOUArray Int Int)
  v_height_of <- newArray (0, 1536) 0 :: IO (IOUArray Int Int)
  v_population <- newArray (0, 256) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_facility <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_facility) (pure (30 :: Int))) $ do
          v_x <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<=) (readIORef v_x) (pure (512 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_x) (pure (0 :: Int)) >>= uncurry (writeArray v_head_at)
            liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_x
            pure ()
          v_elevation <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<=) (readIORef v_elevation) (pure (256 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_elevation) (pure (0 :: Int)) >>= uncurry (writeArray v_population)
            liftIO $ (liftA2 (+) (readIORef v_elevation) (pure (1 :: Int))) >>= writeIORef v_elevation
            pure ()
          v_item <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_item) (pure (768 :: Int))) $ do
            v_left <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_item) (pure (131 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_item) (pure (29 :: Int))) (pure (17 :: Int)))) (liftA2 (*) (readIORef v_facility) (pure (67 :: Int)))) (pure (512 :: Int))) >>= newIORef)
            v_right <- liftIO ((liftA2 (+) (liftA2 (+) (readIORef v_left) (pure (2 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_item) (pure (17 :: Int))) (liftA2 (*) (readIORef v_facility) (pure (23 :: Int)))) (pure (57 :: Int)))) >>= newIORef)
            ifIO (liftA2 (>) (readIORef v_right) (pure (512 :: Int))) (do
              liftIO $ (pure (512 :: Int)) >>= writeIORef v_right
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_item) (pure (31 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_item) (pure (17 :: Int))) (pure (7 :: Int)))) (liftA2 (*) (readIORef v_facility) (pure (43 :: Int)))) (pure (256 :: Int)))) >>= writeIORef v_elevation
            v_open_edge <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_item) (pure (2 :: Int))) (pure (1 :: Int))) >>= newIORef)
            v_close_edge <- liftIO ((liftA2 (+) (readIORef v_open_edge) (pure (1 :: Int))) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_open_edge) (((readIORef v_left) >>= readArray v_head_at)) >>= uncurry (writeArray v_next_event)
            liftIO $ liftA2 (,) (readIORef v_open_edge) (readIORef v_elevation) >>= uncurry (writeArray v_height_of)
            liftIO $ liftA2 (,) (readIORef v_left) (readIORef v_open_edge) >>= uncurry (writeArray v_head_at)
            liftIO $ liftA2 (,) (readIORef v_close_edge) (((readIORef v_right) >>= readArray v_head_at)) >>= uncurry (writeArray v_next_event)
            liftIO $ liftA2 (,) (readIORef v_close_edge) (readIORef v_elevation) >>= uncurry (writeArray v_height_of)
            liftIO $ liftA2 (,) (readIORef v_right) (readIORef v_close_edge) >>= uncurry (writeArray v_head_at)
            liftIO $ (liftA2 (+) (readIORef v_item) (pure (1 :: Int))) >>= writeIORef v_item
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_x
          v_peak <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_previous <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_filled_area <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<=) (readIORef v_x) (pure (512 :: Int))) $ do
            v_event_id <- liftIO ((((readIORef v_x) >>= readArray v_head_at)) >>= newIORef)
            whileIO (liftA2 (>) (readIORef v_event_id) (pure (0 :: Int))) $ do
              liftIO $ (((readIORef v_event_id) >>= readArray v_height_of)) >>= writeIORef v_elevation
              ifIO (liftA2 (==) (liftA2 rem (readIORef v_event_id) (pure (2 :: Int))) (pure (1 :: Int))) (do
                liftIO $ liftA2 (,) (readIORef v_elevation) (liftA2 (+) (((readIORef v_elevation) >>= readArray v_population)) (pure (1 :: Int))) >>= uncurry (writeArray v_population)
                ifIO (liftA2 (>) (readIORef v_elevation) (readIORef v_peak)) (do
                  liftIO $ (readIORef v_elevation) >>= writeIORef v_peak
                  pure ()) (do
                  pure ())
                pure ()) (do
                liftIO $ liftA2 (,) (readIORef v_elevation) (liftA2 (-) (((readIORef v_elevation) >>= readArray v_population)) (pure (1 :: Int))) >>= uncurry (writeArray v_population)
                pure ())
              liftIO $ (((readIORef v_event_id) >>= readArray v_next_event)) >>= writeIORef v_event_id
              pure ()
            whileIO (((liftA2 (>) (readIORef v_peak) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (==) (((readIORef v_peak) >>= readArray v_population)) (pure (0 :: Int))) else pure False)) $ do
              liftIO $ (liftA2 (-) (readIORef v_peak) (pure (1 :: Int))) >>= writeIORef v_peak
              pure ()
            ifIO (liftA2 (/=) (readIORef v_peak) (readIORef v_previous)) (do
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_x) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_peak) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ (readIORef v_peak) >>= writeIORef v_previous
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readIORef v_filled_area) (readIORef v_peak)) >>= writeIORef v_filled_area
            liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_x
            pure ()
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_filled_area) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (liftA2 (+) (readIORef v_facility) (pure (1 :: Int))) >>= writeIORef v_facility
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
