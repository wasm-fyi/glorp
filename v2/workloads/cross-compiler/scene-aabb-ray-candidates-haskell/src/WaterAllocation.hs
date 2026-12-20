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
  v_min_x <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  v_max_x <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  v_min_y <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  v_max_y <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  v_pending <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_scene <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_scene) (pure (26 :: Int))) $ do
          v_item <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_item) (pure (256 :: Int))) $ do
            v_sector_x <- liftIO ((liftA2 rem (liftA2 quot (readIORef v_item) (pure (16 :: Int))) (pure (4 :: Int))) >>= newIORef)
            v_sector_y <- liftIO ((liftA2 rem (liftA2 quot (readIORef v_item) (pure (64 :: Int))) (pure (4 :: Int))) >>= newIORef)
            v_x <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_sector_x) (pure (128 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_item) (pure (97 :: Int))) (liftA2 (*) (readIORef v_scene) (pure (71 :: Int)))) (pure (113 :: Int)))) >>= newIORef)
            v_y <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_sector_y) (pure (128 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_item) (pure (71 :: Int))) (liftA2 (*) (readIORef v_scene) (pure (97 :: Int)))) (pure (113 :: Int)))) >>= newIORef)
            liftIO $ liftA2 (,) (liftA2 (+) (pure (256 :: Int)) (readIORef v_item)) (readIORef v_x) >>= uncurry (writeArray v_min_x)
            liftIO $ liftA2 (,) (liftA2 (+) (pure (256 :: Int)) (readIORef v_item)) (readIORef v_y) >>= uncurry (writeArray v_min_y)
            liftIO $ liftA2 (,) (liftA2 (+) (pure (256 :: Int)) (readIORef v_item)) (liftA2 (+) (liftA2 (+) (readIORef v_x) (pure (4 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_item) (pure (43 :: Int))) (liftA2 (*) (readIORef v_scene) (pure (17 :: Int)))) (pure (29 :: Int)))) >>= uncurry (writeArray v_max_x)
            liftIO $ liftA2 (,) (liftA2 (+) (pure (256 :: Int)) (readIORef v_item)) (liftA2 (+) (liftA2 (+) (readIORef v_y) (pure (4 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_item) (pure (37 :: Int))) (liftA2 (*) (readIORef v_scene) (pure (23 :: Int)))) (pure (25 :: Int)))) >>= uncurry (writeArray v_max_y)
            liftIO $ (liftA2 (+) (readIORef v_item) (pure (1 :: Int))) >>= writeIORef v_item
            pure ()
          v_node_id <- liftIO ((pure (255 :: Int)) >>= newIORef)
          whileIO (liftA2 (>) (readIORef v_node_id) (pure (0 :: Int))) $ do
            v_left <- liftIO ((liftA2 (*) (pure (2 :: Int)) (readIORef v_node_id)) >>= newIORef)
            v_right <- liftIO ((liftA2 (+) (readIORef v_left) (pure (1 :: Int))) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_node_id) (((readIORef v_left) >>= readArray v_min_x)) >>= uncurry (writeArray v_min_x)
            liftIO $ liftA2 (,) (readIORef v_node_id) (((readIORef v_left) >>= readArray v_min_y)) >>= uncurry (writeArray v_min_y)
            liftIO $ liftA2 (,) (readIORef v_node_id) (((readIORef v_left) >>= readArray v_max_x)) >>= uncurry (writeArray v_max_x)
            liftIO $ liftA2 (,) (readIORef v_node_id) (((readIORef v_left) >>= readArray v_max_y)) >>= uncurry (writeArray v_max_y)
            ifIO (liftA2 (<) (((readIORef v_right) >>= readArray v_min_x)) (((readIORef v_node_id) >>= readArray v_min_x))) (do
              liftIO $ liftA2 (,) (readIORef v_node_id) (((readIORef v_right) >>= readArray v_min_x)) >>= uncurry (writeArray v_min_x)
              pure ()) (do
              pure ())
            ifIO (liftA2 (<) (((readIORef v_right) >>= readArray v_min_y)) (((readIORef v_node_id) >>= readArray v_min_y))) (do
              liftIO $ liftA2 (,) (readIORef v_node_id) (((readIORef v_right) >>= readArray v_min_y)) >>= uncurry (writeArray v_min_y)
              pure ()) (do
              pure ())
            ifIO (liftA2 (>) (((readIORef v_right) >>= readArray v_max_x)) (((readIORef v_node_id) >>= readArray v_max_x))) (do
              liftIO $ liftA2 (,) (readIORef v_node_id) (((readIORef v_right) >>= readArray v_max_x)) >>= uncurry (writeArray v_max_x)
              pure ()) (do
              pure ())
            ifIO (liftA2 (>) (((readIORef v_right) >>= readArray v_max_y)) (((readIORef v_node_id) >>= readArray v_max_y))) (do
              liftIO $ liftA2 (,) (readIORef v_node_id) (((readIORef v_right) >>= readArray v_max_y)) >>= uncurry (writeArray v_max_y)
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (-) (readIORef v_node_id) (pure (1 :: Int))) >>= writeIORef v_node_id
            pure ()
          v_ray_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_ray_id) (pure (320 :: Int))) $ do
            v_x <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_ray_id) (pure (29 :: Int))) (liftA2 (*) (readIORef v_scene) (pure (47 :: Int)))) (pure (99 :: Int))) >>= newIORef)
            v_y <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_ray_id) (pure (31 :: Int))) (liftA2 (*) (readIORef v_scene) (pure (67 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_ray_id) (pure (17 :: Int))) (pure (13 :: Int)))) (pure (512 :: Int))) >>= newIORef)
            v_slope <- liftIO ((liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_ray_id) (pure (53 :: Int))) (liftA2 (*) (readIORef v_scene) (pure (23 :: Int)))) (pure (145 :: Int))) (pure (72 :: Int))) >>= newIORef)
            v_hits <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_hit_ids <- liftIO ((pure (0 :: Int)) >>= newIORef)
            liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (1 :: Int)) >>= uncurry (writeArray v_pending)
            v_depth <- liftIO ((pure (1 :: Int)) >>= newIORef)
            whileIO (liftA2 (>) (readIORef v_depth) (pure (0 :: Int))) $ do
              liftIO $ (liftA2 (-) (readIORef v_depth) (pure (1 :: Int))) >>= writeIORef v_depth
              liftIO $ (((readIORef v_depth) >>= readArray v_pending)) >>= writeIORef v_node_id
              v_start_x <- liftIO ((((readIORef v_node_id) >>= readArray v_min_x)) >>= newIORef)
              v_stop_x <- liftIO ((((readIORef v_node_id) >>= readArray v_max_x)) >>= newIORef)
              ifIO (liftA2 (>) (readIORef v_x) (readIORef v_start_x)) (do
                liftIO $ (readIORef v_x) >>= writeIORef v_start_x
                pure ()) (do
                pure ())
              ifIO (liftA2 (<=) (readIORef v_start_x) (readIORef v_stop_x)) (do
                v_at_start <- liftIO ((liftA2 (+) (liftA2 (*) (pure (64 :: Int)) (readIORef v_y)) (liftA2 (*) (readIORef v_slope) (liftA2 (-) (readIORef v_start_x) (readIORef v_x)))) >>= newIORef)
                v_at_stop <- liftIO ((liftA2 (+) (liftA2 (*) (pure (64 :: Int)) (readIORef v_y)) (liftA2 (*) (readIORef v_slope) (liftA2 (-) (readIORef v_stop_x) (readIORef v_x)))) >>= newIORef)
                v_bottom <- liftIO ((readIORef v_at_start) >>= newIORef)
                v_top <- liftIO ((readIORef v_at_stop) >>= newIORef)
                ifIO (liftA2 (>) (readIORef v_at_start) (readIORef v_at_stop)) (do
                  liftIO $ (readIORef v_at_stop) >>= writeIORef v_bottom
                  liftIO $ (readIORef v_at_start) >>= writeIORef v_top
                  pure ()) (do
                  pure ())
                ifIO (((liftA2 (>=) (readIORef v_top) (liftA2 (*) (pure (64 :: Int)) (((readIORef v_node_id) >>= readArray v_min_y)))) >>= \pass -> if pass then (liftA2 (<=) (readIORef v_bottom) (liftA2 (*) (pure (64 :: Int)) (((readIORef v_node_id) >>= readArray v_max_y)))) else pure False)) (do
                  ifIO (liftA2 (>=) (readIORef v_node_id) (pure (256 :: Int))) (do
                    liftIO $ (liftA2 (+) (readIORef v_hits) (pure (1 :: Int))) >>= writeIORef v_hits
                    liftIO $ (liftA2 (-) (liftA2 (+) (readIORef v_hit_ids) (readIORef v_node_id)) (pure (255 :: Int))) >>= writeIORef v_hit_ids
                    pure ()) (do
                    liftIO $ liftA2 (,) (readIORef v_depth) (liftA2 (+) (liftA2 (*) (pure (2 :: Int)) (readIORef v_node_id)) (pure (1 :: Int))) >>= uncurry (writeArray v_pending)
                    liftIO $ liftA2 (,) (liftA2 (+) (readIORef v_depth) (pure (1 :: Int))) (liftA2 (*) (pure (2 :: Int)) (readIORef v_node_id)) >>= uncurry (writeArray v_pending)
                    liftIO $ (liftA2 (+) (readIORef v_depth) (pure (2 :: Int))) >>= writeIORef v_depth
                    pure ())
                  pure ()) (do
                  pure ())
                pure ()) (do
                pure ())
              pure ()
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_hits) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_hit_ids) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_ray_id) (pure (1 :: Int))) >>= writeIORef v_ray_id
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_scene) (pure (1 :: Int))) >>= writeIORef v_scene
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
