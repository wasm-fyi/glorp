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
  v_head_at <- newArray (0, 255) 0 :: IO (IOUArray Int Int)
  v_next_box <- newArray (0, 1024) 0 :: IO (IOUArray Int Int)
  v_right_edge <- newArray (0, 1024) 0 :: IO (IOUArray Int Int)
  v_top_edge <- newArray (0, 1024) 0 :: IO (IOUArray Int Int)
  v_bottom_edge <- newArray (0, 1024) 0 :: IO (IOUArray Int Int)
  v_active_box <- newArray (0, 1024) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_floor_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_floor_id) (pure (24 :: Int))) $ do
          v_x <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_x) (pure (256 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_x) (pure (0 :: Int)) >>= uncurry (writeArray v_head_at)
            liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_x
          v_box <- liftIO ((pure (1 :: Int)) >>= newIORef)
          whileIO (liftA2 (<=) (readIORef v_box) (pure (1024 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_box) (pure (37 :: Int))) (liftA2 (*) (readIORef v_floor_id) (pure (43 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_box) (pure (13 :: Int))) (pure (17 :: Int)))) (pure (256 :: Int))) >>= writeIORef v_x
            v_y <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_box) (pure (79 :: Int))) (liftA2 (*) (readIORef v_floor_id) (pure (11 :: Int)))) (liftA2 (*) (liftA2 rem (readIORef v_box) (pure (17 :: Int))) (pure (7 :: Int)))) (pure (512 :: Int))) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_box) (liftA2 (+) (liftA2 (+) (readIORef v_x) (pure (2 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_box) (pure (13 :: Int))) (readIORef v_floor_id)) (pure (35 :: Int)))) >>= uncurry (writeArray v_right_edge)
            liftIO $ liftA2 (,) (readIORef v_box) (readIORef v_y) >>= uncurry (writeArray v_bottom_edge)
            liftIO $ liftA2 (,) (readIORef v_box) (liftA2 (+) (liftA2 (+) (readIORef v_y) (pure (2 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_box) (pure (11 :: Int))) (liftA2 (*) (readIORef v_floor_id) (pure (17 :: Int)))) (pure (50 :: Int)))) >>= uncurry (writeArray v_top_edge)
            liftIO $ liftA2 (,) (readIORef v_box) (((readIORef v_x) >>= readArray v_head_at)) >>= uncurry (writeArray v_next_box)
            liftIO $ liftA2 (,) (readIORef v_x) (readIORef v_box) >>= uncurry (writeArray v_head_at)
            liftIO $ (liftA2 (+) (readIORef v_box) (pure (1 :: Int))) >>= writeIORef v_box
          v_active_count <- liftIO ((pure (0 :: Int)) >>= newIORef)
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_x
          whileIO (liftA2 (<) (readIORef v_x) (pure (256 :: Int))) $ do
            v_old <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_kept <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_old) (readIORef v_active_count)) $ do
              liftIO $ (((readIORef v_old) >>= readArray v_active_box)) >>= writeIORef v_box
              whenIO (liftA2 (>) (((readIORef v_box) >>= readArray v_right_edge)) (readIORef v_x)) $ do
                liftIO $ liftA2 (,) (readIORef v_kept) (readIORef v_box) >>= uncurry (writeArray v_active_box)
                liftIO $ (liftA2 (+) (readIORef v_kept) (pure (1 :: Int))) >>= writeIORef v_kept
              liftIO $ (liftA2 (+) (readIORef v_old) (pure (1 :: Int))) >>= writeIORef v_old
            liftIO $ (readIORef v_kept) >>= writeIORef v_active_count
            liftIO $ (((readIORef v_x) >>= readArray v_head_at)) >>= writeIORef v_box
            whileIO (liftA2 (>) (readIORef v_box) (pure (0 :: Int))) $ do
              v_overlaps <- liftIO ((pure (0 :: Int)) >>= newIORef)
              v_covered <- liftIO ((pure (0 :: Int)) >>= newIORef)
              v_i <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whileIO (liftA2 (<) (readIORef v_i) (readIORef v_active_count)) $ do
                v_other <- liftIO ((((readIORef v_i) >>= readArray v_active_box)) >>= newIORef)
                v_y_lo <- liftIO ((((readIORef v_box) >>= readArray v_bottom_edge)) >>= newIORef)
                v_y_hi <- liftIO ((((readIORef v_box) >>= readArray v_top_edge)) >>= newIORef)
                whenIO (liftA2 (>) (((readIORef v_other) >>= readArray v_bottom_edge)) (readIORef v_y_lo)) $ do
                  liftIO $ (((readIORef v_other) >>= readArray v_bottom_edge)) >>= writeIORef v_y_lo
                whenIO (liftA2 (<) (((readIORef v_other) >>= readArray v_top_edge)) (readIORef v_y_hi)) $ do
                  liftIO $ (((readIORef v_other) >>= readArray v_top_edge)) >>= writeIORef v_y_hi
                whenIO (liftA2 (<) (readIORef v_y_lo) (readIORef v_y_hi)) $ do
                  liftIO $ (liftA2 (+) (readIORef v_overlaps) (pure (1 :: Int))) >>= writeIORef v_overlaps
                  v_right <- liftIO ((((readIORef v_box) >>= readArray v_right_edge)) >>= newIORef)
                  whenIO (liftA2 (<) (((readIORef v_other) >>= readArray v_right_edge)) (readIORef v_right)) $ do
                    liftIO $ (((readIORef v_other) >>= readArray v_right_edge)) >>= writeIORef v_right
                  liftIO $ (liftA2 (+) (readIORef v_covered) (liftA2 (*) (liftA2 (-) (readIORef v_right) (readIORef v_x)) (liftA2 (-) (readIORef v_y_hi) (readIORef v_y_lo)))) >>= writeIORef v_covered
                liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_overlaps) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_covered) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ liftA2 (,) (readIORef v_active_count) (readIORef v_box) >>= uncurry (writeArray v_active_box)
              liftIO $ (liftA2 (+) (readIORef v_active_count) (pure (1 :: Int))) >>= writeIORef v_active_count
              liftIO $ (((readIORef v_box) >>= readArray v_next_box)) >>= writeIORef v_box
            liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_x
          liftIO $ (liftA2 (+) (readIORef v_floor_id) (pure (1 :: Int))) >>= writeIORef v_floor_id
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
