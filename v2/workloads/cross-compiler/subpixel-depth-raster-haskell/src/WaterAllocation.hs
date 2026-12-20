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
  v_depth <- newArray (0, 2303) 0 :: IO (IOUArray Int Int)
  v_materials <- newArray (0, 2303) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_render_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_render_id) (pure (16 :: Int))) $ do
          v_cell <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_cell) (pure (2304 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_cell) (pure (65536 :: Int)) >>= uncurry (writeArray v_depth)
            liftIO $ liftA2 (,) (readIORef v_cell) (pure (0 :: Int)) >>= uncurry (writeArray v_materials)
            liftIO $ (liftA2 (+) (readIORef v_cell) (pure (1 :: Int))) >>= writeIORef v_cell
          v_triangle <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_triangle) (pure (160 :: Int))) $ do
            v_x0 <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_triangle) (pure (97 :: Int))) (liftA2 (*) (readIORef v_render_id) (pure (59 :: Int)))) (pure (190 :: Int))) >>= newIORef)
            v_x1 <- liftIO ((liftA2 (+) (liftA2 (+) (readIORef v_x0) (pure (3 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_triangle) (pure (31 :: Int))) (liftA2 (*) (readIORef v_render_id) (pure (17 :: Int)))) (pure (34 :: Int)))) >>= newIORef)
            v_x2 <- liftIO ((liftA2 (+) (readIORef v_x0) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_triangle) (pure (71 :: Int))) (liftA2 (*) (readIORef v_render_id) (pure (19 :: Int)))) (pure (37 :: Int)))) >>= newIORef)
            v_y0 <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_triangle) (pure (43 :: Int))) (liftA2 (*) (readIORef v_render_id) (pure (71 :: Int)))) (pure (190 :: Int))) >>= newIORef)
            v_y1 <- liftIO ((liftA2 (+) (readIORef v_y0) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_triangle) (pure (83 :: Int))) (liftA2 (*) (readIORef v_render_id) (pure (13 :: Int)))) (pure (39 :: Int)))) >>= newIORef)
            v_y2 <- liftIO ((liftA2 (+) (liftA2 (+) (readIORef v_y0) (pure (3 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_triangle) (pure (59 :: Int))) (liftA2 (*) (readIORef v_render_id) (pure (29 :: Int)))) (pure (32 :: Int)))) >>= newIORef)
            v_z0 <- liftIO ((liftA2 (+) (pure (32 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_triangle) (pure (71 :: Int))) (liftA2 (*) (readIORef v_render_id) (pure (31 :: Int)))) (pure (919 :: Int)))) >>= newIORef)
            v_z1 <- liftIO ((liftA2 (+) (pure (32 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_triangle) (pure (59 :: Int))) (liftA2 (*) (readIORef v_render_id) (pure (53 :: Int)))) (pure (919 :: Int)))) >>= newIORef)
            v_z2 <- liftIO ((liftA2 (+) (pure (32 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_triangle) (pure (131 :: Int))) (liftA2 (*) (readIORef v_render_id) (pure (13 :: Int)))) (pure (919 :: Int)))) >>= newIORef)
            v_right <- liftIO ((readIORef v_x1) >>= newIORef)
            whenIO (liftA2 (>) (readIORef v_x2) (readIORef v_right)) $ do
              liftIO $ (readIORef v_x2) >>= writeIORef v_right
            v_bottom <- liftIO ((readIORef v_y1) >>= newIORef)
            whenIO (liftA2 (>) (readIORef v_y2) (readIORef v_bottom)) $ do
              liftIO $ (readIORef v_y2) >>= writeIORef v_bottom
            v_area <- liftIO ((liftA2 (-) (liftA2 (*) (liftA2 (-) (readIORef v_x1) (readIORef v_x0)) (liftA2 (-) (readIORef v_y2) (readIORef v_y0))) (liftA2 (*) (liftA2 (-) (readIORef v_y1) (readIORef v_y0)) (liftA2 (-) (readIORef v_x2) (readIORef v_x0)))) >>= newIORef)
            whenIO (liftA2 (/=) (readIORef v_area) (pure (0 :: Int))) $ do
              v_direction <- liftIO ((pure (1 :: Int)) >>= newIORef)
              whenIO (liftA2 (<) (readIORef v_area) (pure (0 :: Int))) $ do
                liftIO $ (liftA2 (-) (pure (0 :: Int)) (readIORef v_area)) >>= writeIORef v_area
                liftIO $ (fmap negate (pure (1 :: Int))) >>= writeIORef v_direction
              v_y <- liftIO ((liftA2 quot (readIORef v_y0) (pure (4 :: Int))) >>= newIORef)
              whileIO (((liftA2 (<) (readIORef v_y) (pure (48 :: Int))) >>= \pass -> if pass then (liftA2 (<=) (liftA2 (+) (liftA2 (*) (readIORef v_y) (pure (4 :: Int))) (pure (2 :: Int))) (readIORef v_bottom)) else pure False)) $ do
                v_x <- liftIO ((liftA2 quot (readIORef v_x0) (pure (4 :: Int))) >>= newIORef)
                whileIO (((liftA2 (<) (readIORef v_x) (pure (48 :: Int))) >>= \pass -> if pass then (liftA2 (<=) (liftA2 (+) (liftA2 (*) (readIORef v_x) (pure (4 :: Int))) (pure (2 :: Int))) (readIORef v_right)) else pure False)) $ do
                  v_test_x <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_x) (pure (4 :: Int))) (pure (2 :: Int))) >>= newIORef)
                  v_test_y <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_y) (pure (4 :: Int))) (pure (2 :: Int))) >>= newIORef)
                  v_w0 <- liftIO ((liftA2 (*) (liftA2 (-) (liftA2 (*) (liftA2 (-) (readIORef v_x2) (readIORef v_x1)) (liftA2 (-) (readIORef v_test_y) (readIORef v_y1))) (liftA2 (*) (liftA2 (-) (readIORef v_y2) (readIORef v_y1)) (liftA2 (-) (readIORef v_test_x) (readIORef v_x1)))) (readIORef v_direction)) >>= newIORef)
                  v_w1 <- liftIO ((liftA2 (*) (liftA2 (-) (liftA2 (*) (liftA2 (-) (readIORef v_x0) (readIORef v_x2)) (liftA2 (-) (readIORef v_test_y) (readIORef v_y2))) (liftA2 (*) (liftA2 (-) (readIORef v_y0) (readIORef v_y2)) (liftA2 (-) (readIORef v_test_x) (readIORef v_x2)))) (readIORef v_direction)) >>= newIORef)
                  v_w2 <- liftIO ((liftA2 (-) (liftA2 (-) (readIORef v_area) (readIORef v_w0)) (readIORef v_w1)) >>= newIORef)
                  whenIO (((liftA2 (>=) (readIORef v_w0) (pure (0 :: Int))) >>= \pass -> if pass then (((liftA2 (>=) (readIORef v_w1) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>=) (readIORef v_w2) (pure (0 :: Int))) else pure False)) else pure False)) $ do
                    liftIO $ (liftA2 (+) (liftA2 (*) (readIORef v_y) (pure (48 :: Int))) (readIORef v_x)) >>= writeIORef v_cell
                    v_estimated <- liftIO ((liftA2 quot (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_w0) (readIORef v_z0)) (liftA2 (*) (readIORef v_w1) (readIORef v_z1))) (liftA2 (*) (readIORef v_w2) (readIORef v_z2))) (readIORef v_area)) >>= newIORef)
                    whenIO (liftA2 (<) (readIORef v_estimated) (((readIORef v_cell) >>= readArray v_depth))) $ do
                      liftIO $ liftA2 (,) (readIORef v_cell) (readIORef v_estimated) >>= uncurry (writeArray v_depth)
                      liftIO $ liftA2 (,) (readIORef v_cell) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_triangle) (pure (31 :: Int))) (liftA2 (*) (readIORef v_render_id) (pure (17 :: Int)))) (pure (79 :: Int)))) >>= uncurry (writeArray v_materials)
                  liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_x
                liftIO $ (liftA2 (+) (readIORef v_y) (pure (1 :: Int))) >>= writeIORef v_y
            liftIO $ (liftA2 (+) (readIORef v_triangle) (pure (1 :: Int))) >>= writeIORef v_triangle
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_cell
          whileIO (liftA2 (<) (readIORef v_cell) (pure (2304 :: Int))) $ do
            whenIO (liftA2 (>) (((readIORef v_cell) >>= readArray v_materials)) (pure (0 :: Int))) $ do
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_cell) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (liftA2 (*) (((readIORef v_cell) >>= readArray v_materials)) (pure (1024 :: Int))) (((readIORef v_cell) >>= readArray v_depth))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_cell) (pure (1 :: Int))) >>= writeIORef v_cell
          liftIO $ (liftA2 (+) (readIORef v_render_id) (pure (1 :: Int))) >>= writeIORef v_render_id
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
