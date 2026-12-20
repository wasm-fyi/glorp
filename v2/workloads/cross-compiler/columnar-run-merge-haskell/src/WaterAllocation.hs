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
  v_run_key <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
  v_run_amount <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
  v_cursors <- newArray (0, 15) 0 :: IO (IOUArray Int Int)
  v_winners <- newArray (0, 31) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_day <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_day) (pure (24 :: Int))) $ do
          v_run_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_run_id) (pure (16 :: Int))) $ do
            v_timestamp <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_run_id) (pure (19 :: Int))) (liftA2 (*) (readIORef v_day) (pure (13 :: Int)))) (pure (59 :: Int))) >>= newIORef)
            v_index <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_index) (pure (256 :: Int))) $ do
              liftIO $ (liftA2 (+) (readIORef v_timestamp) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_run_id) (pure (37 :: Int))) (liftA2 (*) (readIORef v_index) (pure (97 :: Int)))) (liftA2 (*) (readIORef v_day) (pure (71 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_index) (pure (19 :: Int))) (pure (13 :: Int)))) (pure (9 :: Int)))) >>= writeIORef v_timestamp
              v_offset <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_run_id) (pure (256 :: Int))) (readIORef v_index)) >>= newIORef)
              liftIO $ liftA2 (,) (readIORef v_offset) (readIORef v_timestamp) >>= uncurry (writeArray v_run_key)
              liftIO $ liftA2 (,) (readIORef v_offset) (liftA2 (+) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_run_id) (pure (19 :: Int))) (liftA2 (*) (readIORef v_index) (pure (23 :: Int)))) (liftA2 (*) (readIORef v_day) (pure (17 :: Int)))) (pure (101 :: Int))) (pure (1 :: Int))) >>= uncurry (writeArray v_run_amount)
              liftIO $ (liftA2 (+) (readIORef v_index) (pure (1 :: Int))) >>= writeIORef v_index
            liftIO $ liftA2 (,) (readIORef v_run_id) (pure (0 :: Int)) >>= uncurry (writeArray v_cursors)
            liftIO $ liftA2 (,) (liftA2 (+) (pure (16 :: Int)) (readIORef v_run_id)) (readIORef v_run_id) >>= uncurry (writeArray v_winners)
            liftIO $ (liftA2 (+) (readIORef v_run_id) (pure (1 :: Int))) >>= writeIORef v_run_id
          v_node_id <- liftIO ((pure (15 :: Int)) >>= newIORef)
          whileIO (liftA2 (>) (readIORef v_node_id) (pure (0 :: Int))) $ do
            v_left <- liftIO ((((liftA2 (*) (pure (2 :: Int)) (readIORef v_node_id)) >>= readArray v_winners)) >>= newIORef)
            v_right <- liftIO ((((liftA2 (+) (liftA2 (*) (pure (2 :: Int)) (readIORef v_node_id)) (pure (1 :: Int))) >>= readArray v_winners)) >>= newIORef)
            v_candidate <- liftIO ((readIORef v_right) >>= newIORef)
            whenIO (liftA2 (<=) (((liftA2 (*) (pure (256 :: Int)) (readIORef v_left)) >>= readArray v_run_key)) (((liftA2 (*) (pure (256 :: Int)) (readIORef v_right)) >>= readArray v_run_key))) $ do
              liftIO $ (readIORef v_left) >>= writeIORef v_candidate
            liftIO $ liftA2 (,) (readIORef v_node_id) (readIORef v_candidate) >>= uncurry (writeArray v_winners)
            liftIO $ (liftA2 (-) (readIORef v_node_id) (pure (1 :: Int))) >>= writeIORef v_node_id
          v_last_key <- liftIO ((pure (16384 :: Int)) >>= newIORef)
          v_quantity <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_input_count <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_input_count) (pure (4096 :: Int))) $ do
            liftIO $ (((pure (1 :: Int)) >>= readArray v_winners)) >>= writeIORef v_run_id
            v_cursor <- liftIO ((((readIORef v_run_id) >>= readArray v_cursors)) >>= newIORef)
            v_offset <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_run_id) (pure (256 :: Int))) (readIORef v_cursor)) >>= newIORef)
            v_key <- liftIO ((((readIORef v_offset) >>= readArray v_run_key)) >>= newIORef)
            whenIO (liftA2 (/=) (readIORef v_key) (readIORef v_last_key)) $ do
              whenIO (liftA2 (>) (readIORef v_quantity) (pure (0 :: Int))) $ do
                liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_last_key) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
                liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_quantity) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ (readIORef v_key) >>= writeIORef v_last_key
              liftIO $ (pure (0 :: Int)) >>= writeIORef v_quantity
            liftIO $ (liftA2 (+) (readIORef v_quantity) (((readIORef v_offset) >>= readArray v_run_amount))) >>= writeIORef v_quantity
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_run_id) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ liftA2 (,) (readIORef v_run_id) (liftA2 (+) (readIORef v_cursor) (pure (1 :: Int))) >>= uncurry (writeArray v_cursors)
            liftIO $ (liftA2 quot (liftA2 (+) (pure (16 :: Int)) (readIORef v_run_id)) (pure (2 :: Int))) >>= writeIORef v_node_id
            whileIO (liftA2 (>) (readIORef v_node_id) (pure (0 :: Int))) $ do
              v_left <- liftIO ((((liftA2 (*) (pure (2 :: Int)) (readIORef v_node_id)) >>= readArray v_winners)) >>= newIORef)
              v_right <- liftIO ((((liftA2 (+) (liftA2 (*) (pure (2 :: Int)) (readIORef v_node_id)) (pure (1 :: Int))) >>= readArray v_winners)) >>= newIORef)
              v_left_key <- liftIO ((pure (16384 :: Int)) >>= newIORef)
              v_right_key <- liftIO ((pure (16384 :: Int)) >>= newIORef)
              v_front <- liftIO ((((readIORef v_left) >>= readArray v_cursors)) >>= newIORef)
              whenIO (liftA2 (<) (readIORef v_front) (pure (256 :: Int))) $ do
                liftIO $ (((liftA2 (+) (liftA2 (*) (pure (256 :: Int)) (readIORef v_left)) (readIORef v_front)) >>= readArray v_run_key)) >>= writeIORef v_left_key
              liftIO $ (((readIORef v_right) >>= readArray v_cursors)) >>= writeIORef v_front
              whenIO (liftA2 (<) (readIORef v_front) (pure (256 :: Int))) $ do
                liftIO $ (((liftA2 (+) (liftA2 (*) (pure (256 :: Int)) (readIORef v_right)) (readIORef v_front)) >>= readArray v_run_key)) >>= writeIORef v_right_key
              v_candidate <- liftIO ((readIORef v_right) >>= newIORef)
              whenIO (liftA2 (<=) (readIORef v_left_key) (readIORef v_right_key)) $ do
                liftIO $ (readIORef v_left) >>= writeIORef v_candidate
              liftIO $ liftA2 (,) (readIORef v_node_id) (readIORef v_candidate) >>= uncurry (writeArray v_winners)
              liftIO $ (liftA2 quot (readIORef v_node_id) (pure (2 :: Int))) >>= writeIORef v_node_id
            liftIO $ (liftA2 (+) (readIORef v_input_count) (pure (1 :: Int))) >>= writeIORef v_input_count
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_last_key) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_quantity) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (liftA2 (+) (readIORef v_day) (pure (1 :: Int))) >>= writeIORef v_day
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
