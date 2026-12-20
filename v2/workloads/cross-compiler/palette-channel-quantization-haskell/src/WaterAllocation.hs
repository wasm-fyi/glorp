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
  v_pixels <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
  v_weights <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  v_group_lo <- newArray (0, 15) 0 :: IO (IOUArray Int Int)
  v_group_hi <- newArray (0, 15) 0 :: IO (IOUArray Int Int)
  v_palette <- newArray (0, 15) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_frame <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_frame) (pure (28 :: Int))) $ do
          v_index <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_index) (pure (512 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_index) (pure (0 :: Int)) >>= uncurry (writeArray v_weights)
            liftIO $ (liftA2 (+) (readIORef v_index) (pure (1 :: Int))) >>= writeIORef v_index
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_index
          whileIO (liftA2 (<) (readIORef v_index) (pure (4096 :: Int))) $ do
            v_x <- liftIO ((liftA2 rem (readIORef v_index) (pure (64 :: Int))) >>= newIORef)
            v_y <- liftIO ((liftA2 quot (readIORef v_index) (pure (64 :: Int))) >>= newIORef)
            v_r <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 quot (readIORef v_x) (pure (9 :: Int))) (liftA2 quot (readIORef v_y) (pure (15 :: Int)))) (liftA2 (*) (readIORef v_frame) (pure (31 :: Int)))) (liftA2 rem (readIORef v_index) (pure (5 :: Int)))) (pure (8 :: Int))) >>= newIORef)
            v_g <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 quot (readIORef v_y) (pure (6 :: Int))) (liftA2 quot (readIORef v_x) (pure (11 :: Int)))) (liftA2 (*) (readIORef v_frame) (pure (17 :: Int)))) (liftA2 rem (readIORef v_index) (pure (7 :: Int)))) (pure (8 :: Int))) >>= newIORef)
            v_b <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 quot (readIORef v_x) (pure (11 :: Int))) (liftA2 quot (readIORef v_y) (pure (13 :: Int)))) (liftA2 (*) (readIORef v_frame) (pure (13 :: Int)))) (liftA2 rem (readIORef v_index) (pure (3 :: Int)))) (pure (8 :: Int))) >>= newIORef)
            v_packed <- liftIO ((liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_r) (pure (64 :: Int))) (liftA2 (*) (readIORef v_g) (pure (8 :: Int)))) (readIORef v_b)) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_index) (readIORef v_packed) >>= uncurry (writeArray v_pixels)
            liftIO $ liftA2 (,) (readIORef v_packed) (liftA2 (+) (((readIORef v_packed) >>= readArray v_weights)) (pure (1 :: Int))) >>= uncurry (writeArray v_weights)
            liftIO $ (liftA2 (+) (readIORef v_index) (pure (1 :: Int))) >>= writeIORef v_index
          liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray v_group_lo)
          liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (511 :: Int)) >>= uncurry (writeArray v_group_hi)
          v_groups <- liftIO ((pure (1 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_groups) (pure (16 :: Int))) $ do
            v_selected <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_best <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_group_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_group_id) (readIORef v_groups)) $ do
              v_lo <- liftIO ((((readIORef v_group_id) >>= readArray v_group_lo)) >>= newIORef)
              v_hi <- liftIO ((((readIORef v_group_id) >>= readArray v_group_hi)) >>= newIORef)
              v_count <- liftIO ((pure (0 :: Int)) >>= newIORef)
              v_color <- liftIO ((readIORef v_lo) >>= newIORef)
              whileIO (liftA2 (<=) (readIORef v_color) (readIORef v_hi)) $ do
                liftIO $ (liftA2 (+) (readIORef v_count) (((readIORef v_color) >>= readArray v_weights))) >>= writeIORef v_count
                liftIO $ (liftA2 (+) (readIORef v_color) (pure (1 :: Int))) >>= writeIORef v_color
              v_cost <- liftIO ((liftA2 (*) (readIORef v_count) (liftA2 (-) (readIORef v_hi) (readIORef v_lo))) >>= newIORef)
              whenIO (liftA2 (>) (readIORef v_cost) (readIORef v_best)) $ do
                liftIO $ (readIORef v_cost) >>= writeIORef v_best
                liftIO $ (readIORef v_group_id) >>= writeIORef v_selected
              liftIO $ (liftA2 (+) (readIORef v_group_id) (pure (1 :: Int))) >>= writeIORef v_group_id
            v_lo <- liftIO ((((readIORef v_selected) >>= readArray v_group_lo)) >>= newIORef)
            v_hi <- liftIO ((((readIORef v_selected) >>= readArray v_group_hi)) >>= newIORef)
            v_count <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_color <- liftIO ((readIORef v_lo) >>= newIORef)
            whileIO (liftA2 (<=) (readIORef v_color) (readIORef v_hi)) $ do
              liftIO $ (liftA2 (+) (readIORef v_count) (((readIORef v_color) >>= readArray v_weights))) >>= writeIORef v_count
              liftIO $ (liftA2 (+) (readIORef v_color) (pure (1 :: Int))) >>= writeIORef v_color
            liftIO $ (readIORef v_lo) >>= writeIORef v_color
            v_left_count <- liftIO ((((readIORef v_color) >>= readArray v_weights)) >>= newIORef)
            whileIO (((liftA2 (<) (liftA2 (*) (pure (2 :: Int)) (readIORef v_left_count)) (readIORef v_count)) >>= \pass -> if pass then (liftA2 (<) (readIORef v_color) (liftA2 (-) (readIORef v_hi) (pure (1 :: Int)))) else pure False)) $ do
              liftIO $ (liftA2 (+) (readIORef v_color) (pure (1 :: Int))) >>= writeIORef v_color
              liftIO $ (liftA2 (+) (readIORef v_left_count) (((readIORef v_color) >>= readArray v_weights))) >>= writeIORef v_left_count
            liftIO $ liftA2 (,) (readIORef v_selected) (readIORef v_color) >>= uncurry (writeArray v_group_hi)
            liftIO $ liftA2 (,) (readIORef v_groups) (liftA2 (+) (readIORef v_color) (pure (1 :: Int))) >>= uncurry (writeArray v_group_lo)
            liftIO $ liftA2 (,) (readIORef v_groups) (readIORef v_hi) >>= uncurry (writeArray v_group_hi)
            liftIO $ (liftA2 (+) (readIORef v_groups) (pure (1 :: Int))) >>= writeIORef v_groups
          v_group_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_group_id) (readIORef v_groups)) $ do
            v_color <- liftIO ((((readIORef v_group_id) >>= readArray v_group_lo)) >>= newIORef)
            v_count <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_sr <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_sg <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_sb <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<=) (readIORef v_color) (((readIORef v_group_id) >>= readArray v_group_hi))) $ do
              v_weight <- liftIO ((((readIORef v_color) >>= readArray v_weights)) >>= newIORef)
              liftIO $ (liftA2 (+) (readIORef v_count) (readIORef v_weight)) >>= writeIORef v_count
              liftIO $ (liftA2 (+) (readIORef v_sr) (liftA2 (*) (readIORef v_weight) (liftA2 quot (readIORef v_color) (pure (64 :: Int))))) >>= writeIORef v_sr
              liftIO $ (liftA2 (+) (readIORef v_sg) (liftA2 (*) (readIORef v_weight) (liftA2 rem (liftA2 quot (readIORef v_color) (pure (8 :: Int))) (pure (8 :: Int))))) >>= writeIORef v_sg
              liftIO $ (liftA2 (+) (readIORef v_sb) (liftA2 (*) (readIORef v_weight) (liftA2 rem (readIORef v_color) (pure (8 :: Int))))) >>= writeIORef v_sb
              liftIO $ (liftA2 (+) (readIORef v_color) (pure (1 :: Int))) >>= writeIORef v_color
            liftIO $ liftA2 (,) (readIORef v_group_id) (pure (0 :: Int)) >>= uncurry (writeArray v_palette)
            whenIO (liftA2 (>) (readIORef v_count) (pure (0 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_group_id) (liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 quot (readIORef v_sr) (readIORef v_count)) (pure (64 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_sg) (readIORef v_count)) (pure (8 :: Int)))) (liftA2 quot (readIORef v_sb) (readIORef v_count))) >>= uncurry (writeArray v_palette)
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_group_id) >>= readArray v_palette)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_group_id) (pure (1 :: Int))) >>= writeIORef v_group_id
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_index
          whileIO (liftA2 (<) (readIORef v_index) (pure (4096 :: Int))) $ do
            v_color <- liftIO ((((readIORef v_index) >>= readArray v_pixels)) >>= newIORef)
            v_r <- liftIO ((liftA2 quot (readIORef v_color) (pure (64 :: Int))) >>= newIORef)
            v_g <- liftIO ((liftA2 rem (liftA2 quot (readIORef v_color) (pure (8 :: Int))) (pure (8 :: Int))) >>= newIORef)
            v_b <- liftIO ((liftA2 rem (readIORef v_color) (pure (8 :: Int))) >>= newIORef)
            v_distance <- liftIO ((pure (1000 :: Int)) >>= newIORef)
            v_nearest <- liftIO ((pure (0 :: Int)) >>= newIORef)
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_group_id
            whileIO (liftA2 (<) (readIORef v_group_id) (readIORef v_groups)) $ do
              liftIO $ (((readIORef v_group_id) >>= readArray v_palette)) >>= writeIORef v_color
              v_dr <- liftIO ((liftA2 (-) (readIORef v_r) (liftA2 quot (readIORef v_color) (pure (64 :: Int)))) >>= newIORef)
              v_dg <- liftIO ((liftA2 (-) (readIORef v_g) (liftA2 rem (liftA2 quot (readIORef v_color) (pure (8 :: Int))) (pure (8 :: Int)))) >>= newIORef)
              v_db <- liftIO ((liftA2 (-) (readIORef v_b) (liftA2 rem (readIORef v_color) (pure (8 :: Int)))) >>= newIORef)
              v_error_value <- liftIO ((liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 (*) (readIORef v_dr) (readIORef v_dr)) (pure (2 :: Int))) (liftA2 (*) (liftA2 (*) (readIORef v_dg) (readIORef v_dg)) (pure (3 :: Int)))) (liftA2 (*) (readIORef v_db) (readIORef v_db))) >>= newIORef)
              whenIO (liftA2 (<) (readIORef v_error_value) (readIORef v_distance)) $ do
                liftIO $ (readIORef v_error_value) >>= writeIORef v_distance
                liftIO $ (readIORef v_group_id) >>= writeIORef v_nearest
              liftIO $ (liftA2 (+) (readIORef v_group_id) (pure (1 :: Int))) >>= writeIORef v_group_id
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_nearest) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_index) (pure (1 :: Int))) >>= writeIORef v_index
          liftIO $ (liftA2 (+) (readIORef v_frame) (pure (1 :: Int))) >>= writeIORef v_frame
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
