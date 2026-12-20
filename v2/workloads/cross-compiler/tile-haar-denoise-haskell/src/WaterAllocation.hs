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
  v_image <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
  v_lifting <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_tile <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_tile) (pure (28 :: Int))) $ do
          v_pos <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_pos) (pure (4096 :: Int))) $ do
            v_y <- liftIO ((liftA2 quot (readIORef v_pos) (pure (64 :: Int))) >>= newIORef)
            v_x <- liftIO ((liftA2 rem (readIORef v_pos) (pure (64 :: Int))) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_pos) (liftA2 (+) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_x) (pure (13 :: Int))) (liftA2 (*) (readIORef v_y) (pure (17 :: Int)))) (liftA2 (*) (liftA2 (*) (liftA2 quot (readIORef v_x) (pure (9 :: Int))) (liftA2 quot (readIORef v_y) (pure (13 :: Int)))) (pure (71 :: Int)))) (liftA2 (*) (readIORef v_tile) (pure (19 :: Int)))) (pure (257 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (liftA2 (*) (readIORef v_x) (readIORef v_y)) (pure (31 :: Int))) (readIORef v_tile)) (pure (23 :: Int)))) >>= uncurry (writeArray v_image)
            liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
          v_span <- liftIO ((pure (64 :: Int)) >>= newIORef)
          whileIO (liftA2 (>) (readIORef v_span) (pure (8 :: Int))) $ do
            v_axis <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_axis) (pure (2 :: Int))) $ do
              v_scan <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whileIO (liftA2 (<) (readIORef v_scan) (readIORef v_span)) $ do
                v_starting <- liftIO ((liftA2 (*) (readIORef v_scan) (pure (64 :: Int))) >>= newIORef)
                v_stride <- liftIO ((pure (1 :: Int)) >>= newIORef)
                whenIO (liftA2 (==) (readIORef v_axis) (pure (1 :: Int))) $ do
                  liftIO $ (readIORef v_scan) >>= writeIORef v_starting
                  liftIO $ (pure (64 :: Int)) >>= writeIORef v_stride
                v_pair <- liftIO ((pure (0 :: Int)) >>= newIORef)
                v_half <- liftIO ((liftA2 quot (readIORef v_span) (pure (2 :: Int))) >>= newIORef)
                whileIO (liftA2 (<) (readIORef v_pair) (readIORef v_half)) $ do
                  v_p <- liftIO ((liftA2 (+) (readIORef v_starting) (liftA2 (*) (liftA2 (*) (readIORef v_pair) (pure (2 :: Int))) (readIORef v_stride))) >>= newIORef)
                  v_a <- liftIO ((((readIORef v_p) >>= readArray v_image)) >>= newIORef)
                  v_d <- liftIO ((liftA2 (-) (((liftA2 (+) (readIORef v_p) (readIORef v_stride)) >>= readArray v_image)) (readIORef v_a)) >>= newIORef)
                  liftIO $ liftA2 (,) (readIORef v_pair) (liftA2 (+) (readIORef v_a) (liftA2 quot (readIORef v_d) (pure (2 :: Int)))) >>= uncurry (writeArray v_lifting)
                  liftIO $ liftA2 (,) (liftA2 (+) (readIORef v_pair) (readIORef v_half)) (readIORef v_d) >>= uncurry (writeArray v_lifting)
                  liftIO $ (liftA2 (+) (readIORef v_pair) (pure (1 :: Int))) >>= writeIORef v_pair
                v_pixel <- liftIO ((pure (0 :: Int)) >>= newIORef)
                whileIO (liftA2 (<) (readIORef v_pixel) (readIORef v_span)) $ do
                  liftIO $ liftA2 (,) (liftA2 (+) (readIORef v_starting) (liftA2 (*) (readIORef v_pixel) (readIORef v_stride))) (((readIORef v_pixel) >>= readArray v_lifting)) >>= uncurry (writeArray v_image)
                  liftIO $ (liftA2 (+) (readIORef v_pixel) (pure (1 :: Int))) >>= writeIORef v_pixel
                liftIO $ (liftA2 (+) (readIORef v_scan) (pure (1 :: Int))) >>= writeIORef v_scan
              liftIO $ (liftA2 (+) (readIORef v_axis) (pure (1 :: Int))) >>= writeIORef v_axis
            liftIO $ (liftA2 quot (readIORef v_span) (pure (2 :: Int))) >>= writeIORef v_span
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_pos
          whileIO (liftA2 (<) (readIORef v_pos) (pure (4096 :: Int))) $ do
            whenIO (((liftA2 (>=) (liftA2 quot (readIORef v_pos) (pure (64 :: Int))) (pure (8 :: Int))) >>= \pass -> if pass then pure True else (liftA2 (>=) (liftA2 rem (readIORef v_pos) (pure (64 :: Int))) (pure (8 :: Int))))) $ do
              v_detail <- liftIO ((((readIORef v_pos) >>= readArray v_image)) >>= newIORef)
              whenIO (((liftA2 (>) (readIORef v_detail) (fmap negate (pure (13 :: Int)))) >>= \pass -> if pass then (liftA2 (<) (readIORef v_detail) (pure (13 :: Int))) else pure False)) $ do
                liftIO $ liftA2 (,) (readIORef v_pos) (pure (0 :: Int)) >>= uncurry (writeArray v_image)
            liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
          liftIO $ (pure (16 :: Int)) >>= writeIORef v_span
          whileIO (liftA2 (<=) (readIORef v_span) (pure (64 :: Int))) $ do
            v_axis <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_axis) (pure (2 :: Int))) $ do
              v_scan <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whileIO (liftA2 (<) (readIORef v_scan) (readIORef v_span)) $ do
                v_starting <- liftIO ((readIORef v_scan) >>= newIORef)
                v_stride <- liftIO ((pure (64 :: Int)) >>= newIORef)
                whenIO (liftA2 (==) (readIORef v_axis) (pure (1 :: Int))) $ do
                  liftIO $ (liftA2 (*) (readIORef v_scan) (pure (64 :: Int))) >>= writeIORef v_starting
                  liftIO $ (pure (1 :: Int)) >>= writeIORef v_stride
                v_pair <- liftIO ((pure (0 :: Int)) >>= newIORef)
                v_half <- liftIO ((liftA2 quot (readIORef v_span) (pure (2 :: Int))) >>= newIORef)
                whileIO (liftA2 (<) (readIORef v_pair) (readIORef v_half)) $ do
                  v_avg <- liftIO ((((liftA2 (+) (readIORef v_starting) (liftA2 (*) (readIORef v_pair) (readIORef v_stride))) >>= readArray v_image)) >>= newIORef)
                  v_d <- liftIO ((((liftA2 (+) (readIORef v_starting) (liftA2 (*) (liftA2 (+) (readIORef v_pair) (readIORef v_half)) (readIORef v_stride))) >>= readArray v_image)) >>= newIORef)
                  v_a <- liftIO ((liftA2 (-) (readIORef v_avg) (liftA2 quot (readIORef v_d) (pure (2 :: Int)))) >>= newIORef)
                  liftIO $ liftA2 (,) (liftA2 (*) (pure (2 :: Int)) (readIORef v_pair)) (readIORef v_a) >>= uncurry (writeArray v_lifting)
                  liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (pure (2 :: Int)) (readIORef v_pair)) (pure (1 :: Int))) (liftA2 (+) (readIORef v_a) (readIORef v_d)) >>= uncurry (writeArray v_lifting)
                  liftIO $ (liftA2 (+) (readIORef v_pair) (pure (1 :: Int))) >>= writeIORef v_pair
                v_pixel <- liftIO ((pure (0 :: Int)) >>= newIORef)
                whileIO (liftA2 (<) (readIORef v_pixel) (readIORef v_span)) $ do
                  liftIO $ liftA2 (,) (liftA2 (+) (readIORef v_starting) (liftA2 (*) (readIORef v_pixel) (readIORef v_stride))) (((readIORef v_pixel) >>= readArray v_lifting)) >>= uncurry (writeArray v_image)
                  liftIO $ (liftA2 (+) (readIORef v_pixel) (pure (1 :: Int))) >>= writeIORef v_pixel
                liftIO $ (liftA2 (+) (readIORef v_scan) (pure (1 :: Int))) >>= writeIORef v_scan
              liftIO $ (liftA2 (+) (readIORef v_axis) (pure (1 :: Int))) >>= writeIORef v_axis
            liftIO $ (liftA2 (*) (readIORef v_span) (pure (2 :: Int))) >>= writeIORef v_span
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_pos
          whileIO (liftA2 (<) (readIORef v_pos) (pure (4096 :: Int))) $ do
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (((readIORef v_pos) >>= readArray v_image)) (pure (1024 :: Int))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
          liftIO $ (liftA2 (+) (readIORef v_tile) (pure (1 :: Int))) >>= writeIORef v_tile
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
