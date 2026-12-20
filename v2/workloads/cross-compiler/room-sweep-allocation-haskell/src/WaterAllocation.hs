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
  v_active_heap <- newArray (0, 2047) 0 :: IO (IOUArray Int Int)
  v_start_heads <- newArray (0, 719) 0 :: IO (IOUArray Int Int)
  v_event_links <- newArray (0, 2047) 0 :: IO (IOUArray Int Int)
  v_release_times <- newArray (0, 2047) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_day <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_day) (pure (24 :: Int))) $ do
          v_minute <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_minute) (pure (720 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_minute) (pure (0 :: Int)) >>= uncurry (writeArray v_start_heads)
            liftIO $ (liftA2 (+) (readIORef v_minute) (pure (1 :: Int))) >>= writeIORef v_minute
            pure ()
          v_event_id <- liftIO ((pure (1 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_event_id) (pure (2048 :: Int))) $ do
            v_start <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_event_id) (pure (101 :: Int))) (liftA2 (*) (liftA2 (*) (liftA2 rem (readIORef v_event_id) (pure (17 :: Int))) (readIORef v_day)) (pure (13 :: Int)))) (pure (720 :: Int))) >>= newIORef)
            ifIO (liftA2 (<) (liftA2 rem (readIORef v_event_id) (pure (5 :: Int))) (pure (2 :: Int))) (do
              liftIO $ (liftA2 (+) (pure (220 :: Int)) (liftA2 rem (readIORef v_event_id) (pure (96 :: Int)))) >>= writeIORef v_start
              pure ()) (do
              pure ())
            liftIO $ liftA2 (,) (readIORef v_event_id) (((readIORef v_start) >>= readArray v_start_heads)) >>= uncurry (writeArray v_event_links)
            liftIO $ liftA2 (,) (readIORef v_start) (readIORef v_event_id) >>= uncurry (writeArray v_start_heads)
            liftIO $ liftA2 (,) (readIORef v_event_id) (liftA2 (+) (liftA2 (+) (readIORef v_start) (pure (5 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_event_id) (pure (19 :: Int))) (liftA2 (*) (readIORef v_day) (pure (11 :: Int)))) (pure (125 :: Int)))) >>= uncurry (writeArray v_release_times)
            liftIO $ (liftA2 (+) (readIORef v_event_id) (pure (1 :: Int))) >>= writeIORef v_event_id
            pure ()
          v_used <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_peak <- liftIO ((pure (0 :: Int)) >>= newIORef)
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_minute
          whileIO (liftA2 (<) (readIORef v_minute) (pure (720 :: Int))) $ do
            v_removing <- liftIO ((pure (1 :: Int)) >>= newIORef)
            whileIO (liftA2 (>) (readIORef v_removing) (pure (0 :: Int))) $ do
              ifIO (liftA2 (==) (readIORef v_used) (pure (0 :: Int))) (do
                liftIO $ (pure (0 :: Int)) >>= writeIORef v_removing
                pure ()) (do
                ifIO (liftA2 (>) (((pure (0 :: Int)) >>= readArray v_active_heap)) (readIORef v_minute)) (do
                  liftIO $ (pure (0 :: Int)) >>= writeIORef v_removing
                  pure ()) (do
                  liftIO $ (liftA2 (-) (readIORef v_used) (pure (1 :: Int))) >>= writeIORef v_used
                  v_replacement <- liftIO ((((readIORef v_used) >>= readArray v_active_heap)) >>= newIORef)
                  v_slot <- liftIO ((pure (0 :: Int)) >>= newIORef)
                  v_fixing <- liftIO ((pure (1 :: Int)) >>= newIORef)
                  whileIO (liftA2 (>) (readIORef v_fixing) (pure (0 :: Int))) $ do
                    v_child <- liftIO ((liftA2 (+) (liftA2 (*) (pure (2 :: Int)) (readIORef v_slot)) (pure (1 :: Int))) >>= newIORef)
                    ifIO (liftA2 (>=) (readIORef v_child) (readIORef v_used)) (do
                      liftIO $ (pure (0 :: Int)) >>= writeIORef v_fixing
                      pure ()) (do
                      ifIO (liftA2 (<) (liftA2 (+) (readIORef v_child) (pure (1 :: Int))) (readIORef v_used)) (do
                        ifIO (liftA2 (<) (((liftA2 (+) (readIORef v_child) (pure (1 :: Int))) >>= readArray v_active_heap)) (((readIORef v_child) >>= readArray v_active_heap))) (do
                          liftIO $ (liftA2 (+) (readIORef v_child) (pure (1 :: Int))) >>= writeIORef v_child
                          pure ()) (do
                          pure ())
                        pure ()) (do
                        pure ())
                      ifIO (liftA2 (>=) (((readIORef v_child) >>= readArray v_active_heap)) (readIORef v_replacement)) (do
                        liftIO $ (pure (0 :: Int)) >>= writeIORef v_fixing
                        pure ()) (do
                        liftIO $ liftA2 (,) (readIORef v_slot) (((readIORef v_child) >>= readArray v_active_heap)) >>= uncurry (writeArray v_active_heap)
                        liftIO $ (readIORef v_child) >>= writeIORef v_slot
                        pure ())
                      pure ())
                    pure ()
                  liftIO $ liftA2 (,) (readIORef v_slot) (readIORef v_replacement) >>= uncurry (writeArray v_active_heap)
                  pure ())
                pure ())
              pure ()
            liftIO $ (((readIORef v_minute) >>= readArray v_start_heads)) >>= writeIORef v_event_id
            whileIO (liftA2 (>) (readIORef v_event_id) (pure (0 :: Int))) $ do
              v_release <- liftIO ((((readIORef v_event_id) >>= readArray v_release_times)) >>= newIORef)
              v_slot <- liftIO ((readIORef v_used) >>= newIORef)
              v_fixing <- liftIO ((pure (1 :: Int)) >>= newIORef)
              whileIO (((liftA2 (>) (readIORef v_slot) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>) (readIORef v_fixing) (pure (0 :: Int))) else pure False)) $ do
                v_parent <- liftIO ((liftA2 quot (liftA2 (-) (readIORef v_slot) (pure (1 :: Int))) (pure (2 :: Int))) >>= newIORef)
                ifIO (liftA2 (<=) (((readIORef v_parent) >>= readArray v_active_heap)) (readIORef v_release)) (do
                  liftIO $ (pure (0 :: Int)) >>= writeIORef v_fixing
                  pure ()) (do
                  liftIO $ liftA2 (,) (readIORef v_slot) (((readIORef v_parent) >>= readArray v_active_heap)) >>= uncurry (writeArray v_active_heap)
                  liftIO $ (readIORef v_parent) >>= writeIORef v_slot
                  pure ())
                pure ()
              liftIO $ liftA2 (,) (readIORef v_slot) (readIORef v_release) >>= uncurry (writeArray v_active_heap)
              liftIO $ (liftA2 (+) (readIORef v_used) (pure (1 :: Int))) >>= writeIORef v_used
              ifIO (liftA2 (>) (readIORef v_used) (readIORef v_peak)) (do
                liftIO $ (readIORef v_used) >>= writeIORef v_peak
                pure ()) (do
                pure ())
              liftIO $ (((readIORef v_event_id) >>= readArray v_event_links)) >>= writeIORef v_event_id
              pure ()
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_used) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_minute) (pure (1 :: Int))) >>= writeIORef v_minute
            pure ()
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_peak) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (liftA2 (+) (readIORef v_day) (pure (1 :: Int))) >>= writeIORef v_day
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
