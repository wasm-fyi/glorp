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
  v_queue_head <- newArray (0, 15) 0 :: IO (IOUArray Int Int)
  v_queue_tail <- newArray (0, 15) 0 :: IO (IOUArray Int Int)
  v_queue_next <- newArray (0, 3455) 0 :: IO (IOUArray Int Int)
  v_job_stock <- newArray (0, 3455) 0 :: IO (IOUArray Int Int)
  v_job_sheets <- newArray (0, 3455) 0 :: IO (IOUArray Int Int)
  v_job_duplex <- newArray (0, 3455) 0 :: IO (IOUArray Int Int)
  v_job_color <- newArray (0, 3455) 0 :: IO (IOUArray Int Int)
  v_machine_clock <- newArray (0, 95) 0 :: IO (IOUArray Int Int)
  v_machine_stock <- newArray (0, 95) 0 :: IO (IOUArray Int Int)
  v_machine_pages <- newArray (0, 95) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_shift <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_shift) (pure (16 :: Int))) $ do
          v_bucket <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_bucket) (pure (16 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_bucket) (pure (0 :: Int)) >>= uncurry (writeArray v_queue_head)
            liftIO $ liftA2 (,) (readIORef v_bucket) (pure (0 :: Int)) >>= uncurry (writeArray v_queue_tail)
            liftIO $ (liftA2 (+) (readIORef v_bucket) (pure (1 :: Int))) >>= writeIORef v_bucket
            pure ()
          v_printer <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_printer) (pure (96 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_printer) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_printer) (pure (19 :: Int))) (liftA2 (*) (readIORef v_shift) (pure (7 :: Int)))) (pure (28 :: Int))) >>= uncurry (writeArray v_machine_clock)
            liftIO $ liftA2 (,) (readIORef v_printer) (liftA2 rem (liftA2 (+) (readIORef v_printer) (readIORef v_shift)) (pure (8 :: Int))) >>= uncurry (writeArray v_machine_stock)
            liftIO $ liftA2 (,) (readIORef v_printer) (pure (0 :: Int)) >>= uncurry (writeArray v_machine_pages)
            liftIO $ (liftA2 (+) (readIORef v_printer) (pure (1 :: Int))) >>= writeIORef v_printer
            pure ()
          v_job <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_job) (pure (3456 :: Int))) $ do
            v_account <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_job) (pure (193 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_job) (pure (17 :: Int))) (pure (87 :: Int)))) (liftA2 (*) (readIORef v_shift) (pure (497 :: Int)))) (pure (997 :: Int))) >>= newIORef)
            v_due <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_account) (pure (311 :: Int))) (liftA2 (*) (readIORef v_job) (pure (53 :: Int)))) (liftA2 (*) (readIORef v_shift) (pure (29 :: Int)))) (pure (480 :: Int))) >>= newIORef)
            liftIO $ (liftA2 quot (readIORef v_due) (pure (30 :: Int))) >>= writeIORef v_bucket
            liftIO $ liftA2 (,) (readIORef v_job) (liftA2 rem (liftA2 (+) (readIORef v_account) (liftA2 quot (readIORef v_job) (pure (11 :: Int)))) (pure (8 :: Int))) >>= uncurry (writeArray v_job_stock)
            liftIO $ liftA2 (,) (readIORef v_job) (liftA2 (+) (pure (2 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_account) (pure (71 :: Int))) (liftA2 (*) (readIORef v_job) (pure (59 :: Int)))) (pure (889 :: Int)))) >>= uncurry (writeArray v_job_sheets)
            liftIO $ liftA2 (,) (readIORef v_job) (liftA2 rem (liftA2 (+) (liftA2 quot (readIORef v_account) (pure (7 :: Int))) (readIORef v_job)) (pure (3 :: Int))) >>= uncurry (writeArray v_job_duplex)
            liftIO $ liftA2 (,) (readIORef v_job) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_account) (pure (3 :: Int))) (liftA2 quot (readIORef v_job) (pure (13 :: Int)))) (pure (7 :: Int))) >>= uncurry (writeArray v_job_color)
            liftIO $ liftA2 (,) (readIORef v_job) (pure (0 :: Int)) >>= uncurry (writeArray v_queue_next)
            ifIO (liftA2 (==) (((readIORef v_bucket) >>= readArray v_queue_head)) (pure (0 :: Int))) (do
              liftIO $ liftA2 (,) (readIORef v_bucket) (liftA2 (+) (readIORef v_job) (pure (1 :: Int))) >>= uncurry (writeArray v_queue_head)
              pure ()) (do
              liftIO $ liftA2 (,) (liftA2 (-) (((readIORef v_bucket) >>= readArray v_queue_tail)) (pure (1 :: Int))) (liftA2 (+) (readIORef v_job) (pure (1 :: Int))) >>= uncurry (writeArray v_queue_next)
              pure ())
            liftIO $ liftA2 (,) (readIORef v_bucket) (liftA2 (+) (readIORef v_job) (pure (1 :: Int))) >>= uncurry (writeArray v_queue_tail)
            liftIO $ (liftA2 (+) (readIORef v_job) (pure (1 :: Int))) >>= writeIORef v_job
            pure ()
          v_late <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_setups <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_cleaning <- liftIO ((pure (0 :: Int)) >>= newIORef)
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_bucket
          whileIO (liftA2 (<) (readIORef v_bucket) (pure (16 :: Int))) $ do
            v_token <- liftIO ((((readIORef v_bucket) >>= readArray v_queue_head)) >>= newIORef)
            whileIO (liftA2 (>) (readIORef v_token) (pure (0 :: Int))) $ do
              liftIO $ (liftA2 (-) (readIORef v_token) (pure (1 :: Int))) >>= writeIORef v_job
              v_sheets <- liftIO ((((readIORef v_job) >>= readArray v_job_sheets)) >>= newIORef)
              v_stock <- liftIO ((((readIORef v_job) >>= readArray v_job_stock)) >>= newIORef)
              v_duplex <- liftIO ((((readIORef v_job) >>= readArray v_job_duplex)) >>= newIORef)
              v_color <- liftIO ((((readIORef v_job) >>= readArray v_job_color)) >>= newIORef)
              v_winner <- liftIO ((pure (0 :: Int)) >>= newIORef)
              v_best_end <- liftIO ((pure (1000000 :: Int)) >>= newIORef)
              v_changed_stock <- liftIO ((pure (0 :: Int)) >>= newIORef)
              v_service <- liftIO ((pure (0 :: Int)) >>= newIORef)
              liftIO $ (pure (0 :: Int)) >>= writeIORef v_printer
              whileIO (liftA2 (<) (readIORef v_printer) (pure (96 :: Int))) $ do
                v_capabilities <- liftIO ((liftA2 rem (readIORef v_printer) (pure (6 :: Int))) >>= newIORef)
                ifIO (((((liftA2 (<) (readIORef v_color) (pure (4 :: Int))) >>= \pass -> if pass then pure True else (liftA2 (>) (readIORef v_capabilities) (pure (1 :: Int))))) >>= \pass -> if pass then (((liftA2 (<) (readIORef v_duplex) (pure (2 :: Int))) >>= \pass -> if pass then pure True else (liftA2 (>) (liftA2 rem (readIORef v_capabilities) (pure (3 :: Int))) (pure (0 :: Int))))) else pure False)) (do
                  v_setup <- liftIO ((pure (0 :: Int)) >>= newIORef)
                  ifIO (liftA2 (/=) (((readIORef v_printer) >>= readArray v_machine_stock)) (readIORef v_stock)) (do
                    liftIO $ (liftA2 (+) (pure (9 :: Int)) (liftA2 (*) (readIORef v_stock) (pure (2 :: Int)))) >>= writeIORef v_setup
                    pure ()) (do
                    pure ())
                  v_maintenance <- liftIO ((pure (0 :: Int)) >>= newIORef)
                  ifIO (liftA2 (/=) (liftA2 quot (((readIORef v_printer) >>= readArray v_machine_pages)) (pure (2600 :: Int))) (liftA2 quot (liftA2 (+) (((readIORef v_printer) >>= readArray v_machine_pages)) (readIORef v_sheets)) (pure (2600 :: Int)))) (do
                    liftIO $ (liftA2 (+) (pure (27 :: Int)) (liftA2 (*) (readIORef v_capabilities) (pure (3 :: Int)))) >>= writeIORef v_maintenance
                    pure ()) (do
                    pure ())
                  v_throughput <- liftIO ((liftA2 (+) (pure (13 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_printer) (pure (19 :: Int))) (liftA2 (*) (readIORef v_capabilities) (pure (23 :: Int)))) (pure (49 :: Int)))) >>= newIORef)
                  ifIO (liftA2 (>) (readIORef v_stock) (pure (5 :: Int))) (do
                    liftIO $ (liftA2 quot (readIORef v_throughput) (pure (2 :: Int))) >>= writeIORef v_throughput
                    pure ()) (do
                    pure ())
                  v_start_time <- liftIO ((((readIORef v_printer) >>= readArray v_machine_clock)) >>= newIORef)
                  v_release_time <- liftIO ((liftA2 (*) (readIORef v_bucket) (pure (21 :: Int))) >>= newIORef)
                  ifIO (liftA2 (<) (readIORef v_start_time) (readIORef v_release_time)) (do
                    liftIO $ (readIORef v_release_time) >>= writeIORef v_start_time
                    pure ()) (do
                    pure ())
                  v_finish <- liftIO ((liftA2 (+) (liftA2 (+) (liftA2 (+) (readIORef v_start_time) (readIORef v_setup)) (readIORef v_maintenance)) (liftA2 quot (liftA2 (-) (liftA2 (+) (readIORef v_sheets) (readIORef v_throughput)) (pure (1 :: Int))) (readIORef v_throughput))) >>= newIORef)
                  ifIO (liftA2 (<) (readIORef v_finish) (readIORef v_best_end)) (do
                    liftIO $ (readIORef v_printer) >>= writeIORef v_winner
                    liftIO $ (readIORef v_finish) >>= writeIORef v_best_end
                    liftIO $ (readIORef v_setup) >>= writeIORef v_changed_stock
                    liftIO $ (readIORef v_maintenance) >>= writeIORef v_service
                    pure ()) (do
                    pure ())
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 (+) (readIORef v_printer) (pure (1 :: Int))) >>= writeIORef v_printer
                pure ()
              ifIO (liftA2 (>) (readIORef v_best_end) (liftA2 (*) (liftA2 (+) (readIORef v_bucket) (pure (1 :: Int))) (pure (30 :: Int)))) (do
                liftIO $ (liftA2 (+) (readIORef v_late) (liftA2 (-) (readIORef v_best_end) (liftA2 (*) (liftA2 (+) (readIORef v_bucket) (pure (1 :: Int))) (pure (30 :: Int))))) >>= writeIORef v_late
                pure ()) (do
                pure ())
              ifIO (liftA2 (>) (readIORef v_changed_stock) (pure (0 :: Int))) (do
                liftIO $ (liftA2 (+) (readIORef v_setups) (pure (1 :: Int))) >>= writeIORef v_setups
                pure ()) (do
                pure ())
              ifIO (liftA2 (>) (readIORef v_service) (pure (0 :: Int))) (do
                liftIO $ (liftA2 (+) (readIORef v_cleaning) (pure (1 :: Int))) >>= writeIORef v_cleaning
                pure ()) (do
                pure ())
              liftIO $ liftA2 (,) (readIORef v_winner) (readIORef v_best_end) >>= uncurry (writeArray v_machine_clock)
              liftIO $ liftA2 (,) (readIORef v_winner) (readIORef v_stock) >>= uncurry (writeArray v_machine_stock)
              liftIO $ liftA2 (,) (readIORef v_winner) (liftA2 (+) (((readIORef v_winner) >>= readArray v_machine_pages)) (readIORef v_sheets)) >>= uncurry (writeArray v_machine_pages)
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (readIORef v_winner) (liftA2 (*) (pure (96 :: Int)) (liftA2 rem (readIORef v_best_end) (pure (113 :: Int))))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ (((readIORef v_job) >>= readArray v_queue_next)) >>= writeIORef v_token
              pure ()
            liftIO $ (liftA2 (+) (readIORef v_bucket) (pure (1 :: Int))) >>= writeIORef v_bucket
            pure ()
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_late) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_setups) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_cleaning) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_printer
          whileIO (liftA2 (<) (readIORef v_printer) (pure (96 :: Int))) $ do
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_printer) >>= readArray v_machine_pages)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_printer) (pure (1 :: Int))) >>= writeIORef v_printer
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_shift) (pure (1 :: Int))) >>= writeIORef v_shift
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
