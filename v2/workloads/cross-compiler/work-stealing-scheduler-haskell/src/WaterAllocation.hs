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
  v_heads <- newArray (0, 7) 0 :: IO (IOUArray Int Int)
  v_tails <- newArray (0, 7) 0 :: IO (IOUArray Int Int)
  v_task_ids <- newArray (0, 8191) 0 :: IO (IOUArray Int Int)
  v_completed <- newArray (0, 7) 0 :: IO (IOUArray Int Int)
  v_busy_until <- newArray (0, 7) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_execution <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_execution) (pure (28 :: Int))) $ do
          v_worker <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_worker) (pure (8 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_worker) (pure (0 :: Int)) >>= uncurry (writeArray v_heads)
            liftIO $ liftA2 (,) (readIORef v_worker) (pure (0 :: Int)) >>= uncurry (writeArray v_tails)
            liftIO $ liftA2 (,) (readIORef v_worker) (pure (0 :: Int)) >>= uncurry (writeArray v_completed)
            liftIO $ liftA2 (,) (readIORef v_worker) (pure (0 :: Int)) >>= uncurry (writeArray v_busy_until)
            liftIO $ (liftA2 (+) (readIORef v_worker) (pure (1 :: Int))) >>= writeIORef v_worker
            pure ()
          v_next_task <- liftIO ((pure (1 :: Int)) >>= newIORef)
          v_tick_index <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_total <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_stolen <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_tick_index) (pure (2048 :: Int))) $ do
            ifIO (((liftA2 (==) (liftA2 rem (readIORef v_tick_index) (pure (11 :: Int))) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (<) (readIORef v_next_task) (pure (900 :: Int))) else pure False)) (do
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_tick_index) (pure (71 :: Int))) (liftA2 (*) (readIORef v_execution) (pure (13 :: Int)))) (pure (8 :: Int))) >>= writeIORef v_worker
              v_tail_pos <- liftIO ((((readIORef v_worker) >>= readArray v_tails)) >>= newIORef)
              liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readIORef v_worker) (pure (1024 :: Int))) (readIORef v_tail_pos)) (readIORef v_next_task) >>= uncurry (writeArray v_task_ids)
              liftIO $ liftA2 (,) (readIORef v_worker) (liftA2 (+) (readIORef v_tail_pos) (pure (1 :: Int))) >>= uncurry (writeArray v_tails)
              liftIO $ (liftA2 (+) (readIORef v_next_task) (pure (1 :: Int))) >>= writeIORef v_next_task
              pure ()) (do
              pure ())
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_worker
            whileIO (liftA2 (<) (readIORef v_worker) (pure (8 :: Int))) $ do
              ifIO (liftA2 (>=) (readIORef v_tick_index) (((readIORef v_worker) >>= readArray v_busy_until))) (do
                v_job <- liftIO ((pure (0 :: Int)) >>= newIORef)
                ifIO (liftA2 (<) (((readIORef v_worker) >>= readArray v_heads)) (((readIORef v_worker) >>= readArray v_tails))) (do
                  v_tail_pos <- liftIO ((liftA2 (-) (((readIORef v_worker) >>= readArray v_tails)) (pure (1 :: Int))) >>= newIORef)
                  liftIO $ (((liftA2 (+) (liftA2 (*) (readIORef v_worker) (pure (1024 :: Int))) (readIORef v_tail_pos)) >>= readArray v_task_ids)) >>= writeIORef v_job
                  liftIO $ liftA2 (,) (readIORef v_worker) (readIORef v_tail_pos) >>= uncurry (writeArray v_tails)
                  pure ()) (do
                  v_offset <- liftIO ((pure (1 :: Int)) >>= newIORef)
                  whileIO (((liftA2 (<) (readIORef v_offset) (pure (8 :: Int))) >>= \pass -> if pass then (liftA2 (==) (readIORef v_job) (pure (0 :: Int))) else pure False)) $ do
                    v_victim <- liftIO ((liftA2 rem (liftA2 (+) (readIORef v_worker) (readIORef v_offset)) (pure (8 :: Int))) >>= newIORef)
                    ifIO (liftA2 (>) (liftA2 (-) (((readIORef v_victim) >>= readArray v_tails)) (((readIORef v_victim) >>= readArray v_heads))) (pure (1 :: Int))) (do
                      v_head_pos <- liftIO ((((readIORef v_victim) >>= readArray v_heads)) >>= newIORef)
                      liftIO $ (((liftA2 (+) (liftA2 (*) (readIORef v_victim) (pure (1024 :: Int))) (readIORef v_head_pos)) >>= readArray v_task_ids)) >>= writeIORef v_job
                      liftIO $ liftA2 (,) (readIORef v_victim) (liftA2 (+) (readIORef v_head_pos) (pure (1 :: Int))) >>= uncurry (writeArray v_heads)
                      liftIO $ (liftA2 (+) (readIORef v_stolen) (pure (1 :: Int))) >>= writeIORef v_stolen
                      pure ()) (do
                      pure ())
                    liftIO $ (liftA2 (+) (readIORef v_offset) (pure (1 :: Int))) >>= writeIORef v_offset
                    pure ()
                  pure ())
                ifIO (liftA2 (>) (readIORef v_job) (pure (0 :: Int))) (do
                  v_duration <- liftIO ((liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_job) (pure (71 :: Int))) (liftA2 (*) (readIORef v_execution) (pure (37 :: Int)))) (pure (19 :: Int)))) >>= newIORef)
                  liftIO $ liftA2 (,) (readIORef v_worker) (liftA2 (+) (readIORef v_tick_index) (readIORef v_duration)) >>= uncurry (writeArray v_busy_until)
                  ifIO (((liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_job) (pure (31 :: Int))) (readIORef v_execution)) (pure (7 :: Int))) (pure (3 :: Int))) >>= \pass -> if pass then (liftA2 (<) (readIORef v_next_task) (pure (898 :: Int))) else pure False)) (do
                    v_tail_pos <- liftIO ((((readIORef v_worker) >>= readArray v_tails)) >>= newIORef)
                    liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readIORef v_worker) (pure (1024 :: Int))) (readIORef v_tail_pos)) (readIORef v_next_task) >>= uncurry (writeArray v_task_ids)
                    liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_worker) (pure (1024 :: Int))) (readIORef v_tail_pos)) (pure (1 :: Int))) (liftA2 (+) (readIORef v_next_task) (pure (1 :: Int))) >>= uncurry (writeArray v_task_ids)
                    liftIO $ liftA2 (,) (readIORef v_worker) (liftA2 (+) (readIORef v_tail_pos) (pure (2 :: Int))) >>= uncurry (writeArray v_tails)
                    liftIO $ (liftA2 (+) (readIORef v_next_task) (pure (2 :: Int))) >>= writeIORef v_next_task
                    pure ()) (do
                    pure ())
                  liftIO $ liftA2 (,) (readIORef v_worker) (liftA2 (+) (((readIORef v_worker) >>= readArray v_completed)) (readIORef v_duration)) >>= uncurry (writeArray v_completed)
                  liftIO $ (liftA2 (+) (readIORef v_total) (pure (1 :: Int))) >>= writeIORef v_total
                  pure ()) (do
                  pure ())
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readIORef v_worker) (pure (1 :: Int))) >>= writeIORef v_worker
              pure ()
            liftIO $ (liftA2 (+) (readIORef v_tick_index) (pure (1 :: Int))) >>= writeIORef v_tick_index
            pure ()
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_total) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_stolen) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_worker
          whileIO (liftA2 (<) (readIORef v_worker) (pure (8 :: Int))) $ do
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_worker) >>= readArray v_completed)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_worker) (pure (1 :: Int))) >>= writeIORef v_worker
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_execution) (pure (1 :: Int))) >>= writeIORef v_execution
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
