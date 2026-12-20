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
  v_coverage_mask <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
  v_pending_mask <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_frame <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_frame) (pure (25 :: Int))) $ do
          v_pixel <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_pixel) (pure (4096 :: Int))) $ do
            v_x <- liftIO ((liftA2 rem (readIORef v_pixel) (pure (64 :: Int))) >>= newIORef)
            v_y <- liftIO ((liftA2 quot (readIORef v_pixel) (pure (64 :: Int))) >>= newIORef)
            v_footprint <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 quot (readIORef v_x) (pure (9 :: Int))) (liftA2 quot (readIORef v_y) (pure (7 :: Int)))) (liftA2 (*) (readIORef v_frame) (liftA2 quot (readIORef v_y) (pure (11 :: Int))))) (liftA2 (*) (readIORef v_x) (pure (3 :: Int)))) (liftA2 (*) (readIORef v_y) (pure (5 :: Int)))) (pure (47 :: Int))) >>= newIORef)
            v_assigned <- liftIO ((pure (0 :: Int)) >>= newIORef)
            ifIO (((liftA2 (<) (readIORef v_footprint) (pure (18 :: Int))) >>= \pass -> if pass then pure True else (((liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (+) (readIORef v_x) (readIORef v_y)) (readIORef v_frame)) (pure (16 :: Int))) (pure (10 :: Int))) >>= \pass -> if pass then (liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (+) (readIORef v_x) (liftA2 (*) (pure (3 :: Int)) (readIORef v_y))) (readIORef v_frame)) (pure (37 :: Int))) (pure (25 :: Int))) else pure False)))) (do
              liftIO $ (pure (1 :: Int)) >>= writeIORef v_assigned
              pure ()) (do
              pure ())
            ifIO (liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_x) (pure (13 :: Int))) (liftA2 (*) (readIORef v_y) (pure (19 :: Int)))) (liftA2 (*) (readIORef v_frame) (pure (17 :: Int)))) (pure (61 :: Int))) (pure (4 :: Int))) (do
              liftIO $ (liftA2 (-) (pure (1 :: Int)) (readIORef v_assigned)) >>= writeIORef v_assigned
              pure ()) (do
              pure ())
            liftIO $ liftA2 (,) (readIORef v_pixel) (readIORef v_assigned) >>= uncurry (writeArray v_coverage_mask)
            liftIO $ (liftA2 (+) (readIORef v_pixel) (pure (1 :: Int))) >>= writeIORef v_pixel
            pure ()
          v_phase <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_phase) (pure (4 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_pixel
            whileIO (liftA2 (<) (readIORef v_pixel) (pure (4096 :: Int))) $ do
              v_count <- liftIO ((((readIORef v_pixel) >>= readArray v_coverage_mask)) >>= newIORef)
              ifIO (liftA2 (>) (liftA2 rem (readIORef v_pixel) (pure (64 :: Int))) (pure (0 :: Int))) (do
                liftIO $ (liftA2 (+) (readIORef v_count) (((liftA2 (-) (readIORef v_pixel) (pure (1 :: Int))) >>= readArray v_coverage_mask))) >>= writeIORef v_count
                pure ()) (do
                pure ())
              ifIO (liftA2 (<) (liftA2 rem (readIORef v_pixel) (pure (64 :: Int))) (pure (63 :: Int))) (do
                liftIO $ (liftA2 (+) (readIORef v_count) (((liftA2 (+) (readIORef v_pixel) (pure (1 :: Int))) >>= readArray v_coverage_mask))) >>= writeIORef v_count
                pure ()) (do
                pure ())
              ifIO (liftA2 (>=) (readIORef v_pixel) (pure (64 :: Int))) (do
                liftIO $ (liftA2 (+) (readIORef v_count) (((liftA2 (-) (readIORef v_pixel) (pure (64 :: Int))) >>= readArray v_coverage_mask))) >>= writeIORef v_count
                pure ()) (do
                pure ())
              ifIO (liftA2 (<) (readIORef v_pixel) (pure (4032 :: Int))) (do
                liftIO $ (liftA2 (+) (readIORef v_count) (((liftA2 (+) (readIORef v_pixel) (pure (64 :: Int))) >>= readArray v_coverage_mask))) >>= writeIORef v_count
                pure ()) (do
                pure ())
              v_assigned <- liftIO ((pure (0 :: Int)) >>= newIORef)
              ifIO (((liftA2 (==) (readIORef v_phase) (pure (0 :: Int))) >>= \pass -> if pass then pure True else (liftA2 (==) (readIORef v_phase) (pure (3 :: Int))))) (do
                ifIO (liftA2 (==) (readIORef v_count) (pure (5 :: Int))) (do
                  liftIO $ (pure (1 :: Int)) >>= writeIORef v_assigned
                  pure ()) (do
                  pure ())
                pure ()) (do
                ifIO (liftA2 (>) (readIORef v_count) (pure (0 :: Int))) (do
                  liftIO $ (pure (1 :: Int)) >>= writeIORef v_assigned
                  pure ()) (do
                  pure ())
                pure ())
              liftIO $ liftA2 (,) (readIORef v_pixel) (readIORef v_assigned) >>= uncurry (writeArray v_pending_mask)
              liftIO $ (liftA2 (+) (readIORef v_pixel) (pure (1 :: Int))) >>= writeIORef v_pixel
              pure ()
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_pixel
            whileIO (liftA2 (<) (readIORef v_pixel) (pure (4096 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_pixel) (((readIORef v_pixel) >>= readArray v_pending_mask)) >>= uncurry (writeArray v_coverage_mask)
              liftIO $ (liftA2 (+) (readIORef v_pixel) (pure (1 :: Int))) >>= writeIORef v_pixel
              pure ()
            liftIO $ (liftA2 (+) (readIORef v_phase) (pure (1 :: Int))) >>= writeIORef v_phase
            pure ()
          v_y <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_y) (pure (64 :: Int))) $ do
            v_x <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_runs <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_prev <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_pixels <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_x) (pure (64 :: Int))) $ do
              v_value <- liftIO ((((liftA2 (+) (liftA2 (*) (readIORef v_y) (pure (64 :: Int))) (readIORef v_x)) >>= readArray v_coverage_mask)) >>= newIORef)
              ifIO (liftA2 (>) (readIORef v_value) (readIORef v_prev)) (do
                liftIO $ (liftA2 (+) (readIORef v_runs) (pure (1 :: Int))) >>= writeIORef v_runs
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readIORef v_pixels) (readIORef v_value)) >>= writeIORef v_pixels
              liftIO $ (readIORef v_value) >>= writeIORef v_prev
              liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_x
              pure ()
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (liftA2 (*) (pure (65 :: Int)) (readIORef v_runs)) (readIORef v_pixels)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_y) (pure (1 :: Int))) >>= writeIORef v_y
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_frame) (pure (1 :: Int))) >>= writeIORef v_frame
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
