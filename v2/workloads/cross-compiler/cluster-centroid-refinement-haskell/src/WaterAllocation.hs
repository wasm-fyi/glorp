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
  v_coordinates_x <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  v_coordinates_y <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  v_coordinates_z <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  v_centroid_x <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  v_centroid_y <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  v_centroid_z <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  v_accum_x <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  v_accum_y <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  v_accum_z <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  v_cluster_count <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_survey <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_survey) (pure (22 :: Int))) $ do
          v_point <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_point) (pure (1024 :: Int))) $ do
            v_motif <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_point) (pure (113 :: Int))) (liftA2 (*) (readIORef v_survey) (pure (17 :: Int)))) (pure (12 :: Int))) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_point) (liftA2 (+) (liftA2 (*) (readIORef v_motif) (pure (31 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_point) (pure (97 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_point) (pure (17 :: Int))) (pure (71 :: Int)))) (liftA2 (*) (readIORef v_survey) (pure (13 :: Int)))) (pure (97 :: Int)))) >>= uncurry (writeArray v_coordinates_x)
            liftIO $ liftA2 (,) (readIORef v_point) (liftA2 (+) (liftA2 (*) (readIORef v_motif) (pure (23 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_point) (pure (113 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_point) (pure (13 :: Int))) (pure (31 :: Int)))) (liftA2 (*) (readIORef v_survey) (pure (37 :: Int)))) (pure (113 :: Int)))) >>= uncurry (writeArray v_coordinates_y)
            liftIO $ liftA2 (,) (readIORef v_point) (liftA2 (+) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_motif) (pure (29 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_point) (pure (31 :: Int))) (pure (17 :: Int)))) (pure (200 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_point) (pure (29 :: Int))) (liftA2 (*) (readIORef v_survey) (pure (31 :: Int)))) (pure (107 :: Int)))) >>= uncurry (writeArray v_coordinates_z)
            liftIO $ (liftA2 (+) (readIORef v_point) (pure (1 :: Int))) >>= writeIORef v_point
          v_cluster <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_cluster) (pure (12 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_cluster) (pure (59 :: Int))) (liftA2 (*) (readIORef v_survey) (pure (11 :: Int)))) (pure (1024 :: Int))) >>= writeIORef v_point
            liftIO $ liftA2 (,) (readIORef v_cluster) (((readIORef v_point) >>= readArray v_coordinates_x)) >>= uncurry (writeArray v_centroid_x)
            liftIO $ liftA2 (,) (readIORef v_cluster) (((readIORef v_point) >>= readArray v_coordinates_y)) >>= uncurry (writeArray v_centroid_y)
            liftIO $ liftA2 (,) (readIORef v_cluster) (((readIORef v_point) >>= readArray v_coordinates_z)) >>= uncurry (writeArray v_centroid_z)
            liftIO $ (liftA2 (+) (readIORef v_cluster) (pure (1 :: Int))) >>= writeIORef v_cluster
          v_iteration <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_iteration) (pure (14 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_cluster
            whileIO (liftA2 (<) (readIORef v_cluster) (pure (12 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_cluster) (pure (0 :: Int)) >>= uncurry (writeArray v_accum_x)
              liftIO $ liftA2 (,) (readIORef v_cluster) (pure (0 :: Int)) >>= uncurry (writeArray v_accum_y)
              liftIO $ liftA2 (,) (readIORef v_cluster) (pure (0 :: Int)) >>= uncurry (writeArray v_accum_z)
              liftIO $ liftA2 (,) (readIORef v_cluster) (pure (0 :: Int)) >>= uncurry (writeArray v_cluster_count)
              liftIO $ (liftA2 (+) (readIORef v_cluster) (pure (1 :: Int))) >>= writeIORef v_cluster
            v_residual <- liftIO ((pure (0 :: Int)) >>= newIORef)
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_point
            whileIO (liftA2 (<) (readIORef v_point) (pure (1024 :: Int))) $ do
              v_x <- liftIO ((((readIORef v_point) >>= readArray v_coordinates_x)) >>= newIORef)
              v_y <- liftIO ((((readIORef v_point) >>= readArray v_coordinates_y)) >>= newIORef)
              v_z <- liftIO ((((readIORef v_point) >>= readArray v_coordinates_z)) >>= newIORef)
              v_best <- liftIO ((pure (1000000 :: Int)) >>= newIORef)
              v_winner <- liftIO ((pure (0 :: Int)) >>= newIORef)
              liftIO $ (pure (0 :: Int)) >>= writeIORef v_cluster
              whileIO (liftA2 (<) (readIORef v_cluster) (pure (12 :: Int))) $ do
                v_dx <- liftIO ((liftA2 (-) (readIORef v_x) (((readIORef v_cluster) >>= readArray v_centroid_x))) >>= newIORef)
                v_dy <- liftIO ((liftA2 (-) (readIORef v_y) (((readIORef v_cluster) >>= readArray v_centroid_y))) >>= newIORef)
                v_dz <- liftIO ((liftA2 (-) (readIORef v_z) (((readIORef v_cluster) >>= readArray v_centroid_z))) >>= newIORef)
                v_distance <- liftIO ((liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_dx) (readIORef v_dx)) (liftA2 (*) (readIORef v_dy) (readIORef v_dy))) (liftA2 (*) (readIORef v_dz) (readIORef v_dz))) >>= newIORef)
                whenIO (liftA2 (<) (readIORef v_distance) (readIORef v_best)) $ do
                  liftIO $ (readIORef v_distance) >>= writeIORef v_best
                  liftIO $ (readIORef v_cluster) >>= writeIORef v_winner
                liftIO $ (liftA2 (+) (readIORef v_cluster) (pure (1 :: Int))) >>= writeIORef v_cluster
              liftIO $ liftA2 (,) (readIORef v_winner) (liftA2 (+) (((readIORef v_winner) >>= readArray v_accum_x)) (readIORef v_x)) >>= uncurry (writeArray v_accum_x)
              liftIO $ liftA2 (,) (readIORef v_winner) (liftA2 (+) (((readIORef v_winner) >>= readArray v_accum_y)) (readIORef v_y)) >>= uncurry (writeArray v_accum_y)
              liftIO $ liftA2 (,) (readIORef v_winner) (liftA2 (+) (((readIORef v_winner) >>= readArray v_accum_z)) (readIORef v_z)) >>= uncurry (writeArray v_accum_z)
              liftIO $ liftA2 (,) (readIORef v_winner) (liftA2 (+) (((readIORef v_winner) >>= readArray v_cluster_count)) (pure (1 :: Int))) >>= uncurry (writeArray v_cluster_count)
              liftIO $ (liftA2 (+) (readIORef v_residual) (readIORef v_best)) >>= writeIORef v_residual
              liftIO $ (liftA2 (+) (readIORef v_point) (pure (1 :: Int))) >>= writeIORef v_point
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_cluster
            whileIO (liftA2 (<) (readIORef v_cluster) (pure (12 :: Int))) $ do
              v_count <- liftIO ((((readIORef v_cluster) >>= readArray v_cluster_count)) >>= newIORef)
              whenIO (liftA2 (>) (readIORef v_count) (pure (0 :: Int))) $ do
                v_x_sum <- liftIO ((((readIORef v_cluster) >>= readArray v_accum_x)) >>= newIORef)
                v_y_sum <- liftIO ((((readIORef v_cluster) >>= readArray v_accum_y)) >>= newIORef)
                v_z_sum <- liftIO ((((readIORef v_cluster) >>= readArray v_accum_z)) >>= newIORef)
                liftIO $ liftA2 (,) (readIORef v_cluster) (liftA2 quot (readIORef v_x_sum) (readIORef v_count)) >>= uncurry (writeArray v_centroid_x)
                liftIO $ liftA2 (,) (readIORef v_cluster) (liftA2 quot (readIORef v_y_sum) (readIORef v_count)) >>= uncurry (writeArray v_centroid_y)
                liftIO $ liftA2 (,) (readIORef v_cluster) (liftA2 quot (readIORef v_z_sum) (readIORef v_count)) >>= uncurry (writeArray v_centroid_z)
              liftIO $ (liftA2 (+) (readIORef v_cluster) (pure (1 :: Int))) >>= writeIORef v_cluster
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_residual) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_iteration) (pure (1 :: Int))) >>= writeIORef v_iteration
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_cluster
          whileIO (liftA2 (<) (readIORef v_cluster) (pure (12 :: Int))) $ do
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (liftA2 (+) (liftA2 (*) (((readIORef v_cluster) >>= readArray v_centroid_x)) (pure (11 :: Int))) (liftA2 (*) (((readIORef v_cluster) >>= readArray v_centroid_y)) (pure (17 :: Int)))) (liftA2 (*) (((readIORef v_cluster) >>= readArray v_centroid_z)) (pure (23 :: Int)))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_cluster) >>= readArray v_cluster_count)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_cluster) (pure (1 :: Int))) >>= writeIORef v_cluster
          liftIO $ (liftA2 (+) (readIORef v_survey) (pure (1 :: Int))) >>= writeIORef v_survey
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
