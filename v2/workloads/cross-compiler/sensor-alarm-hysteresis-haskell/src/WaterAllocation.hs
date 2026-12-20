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
  v_calibration <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  v_filtered <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  v_state_at <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  v_persistence <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  v_faults <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_installation <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_installation) (pure (28 :: Int))) $ do
          v_station <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_station) (pure (64 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_station) (liftA2 (+) (pure (100 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_station) (pure (97 :: Int))) (liftA2 (*) (readIORef v_installation) (pure (71 :: Int)))) (pure (281 :: Int)))) >>= uncurry (writeArray v_calibration)
            liftIO $ liftA2 (,) (readIORef v_station) (((readIORef v_station) >>= readArray v_calibration)) >>= uncurry (writeArray v_filtered)
            liftIO $ liftA2 (,) (readIORef v_station) (pure (0 :: Int)) >>= uncurry (writeArray v_state_at)
            liftIO $ liftA2 (,) (readIORef v_station) (pure (0 :: Int)) >>= uncurry (writeArray v_persistence)
            liftIO $ liftA2 (,) (readIORef v_station) (pure (0 :: Int)) >>= uncurry (writeArray v_faults)
            liftIO $ (liftA2 (+) (readIORef v_station) (pure (1 :: Int))) >>= writeIORef v_station
            pure ()
          v_t <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_t) (pure (768 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_station
            whileIO (liftA2 (<) (readIORef v_station) (pure (64 :: Int))) $ do
              v_phase <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_t) (pure (17 :: Int))) (liftA2 (*) (readIORef v_station) (pure (31 :: Int)))) (liftA2 (*) (readIORef v_installation) (pure (71 :: Int)))) (pure (157 :: Int))) >>= newIORef)
              v_signal <- liftIO ((liftA2 (-) (liftA2 (+) (((readIORef v_station) >>= readArray v_calibration)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_t) (pure (71 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_t) (pure (27 :: Int))) (pure (19 :: Int)))) (liftA2 (*) (readIORef v_station) (pure (31 :: Int)))) (pure (67 :: Int)))) (pure (31 :: Int))) >>= newIORef)
              ifIO (liftA2 (>) (readIORef v_phase) (pure (91 :: Int))) (do
                liftIO $ (liftA2 (+) (liftA2 (+) (readIORef v_signal) (pure (81 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_phase) (pure (13 :: Int))) (liftA2 (*) (readIORef v_station) (pure (17 :: Int)))) (pure (61 :: Int)))) >>= writeIORef v_signal
                pure ()) (do
                pure ())
              ifIO (liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_station) (pure (47 :: Int))) (liftA2 (*) (readIORef v_installation) (pure (37 :: Int)))) (liftA2 (*) (readIORef v_t) (pure (31 :: Int)))) (pure (87 :: Int))) (pure (3 :: Int))) (do
                liftIO $ liftA2 (,) (readIORef v_station) (liftA2 (+) (((readIORef v_station) >>= readArray v_faults)) (pure (1 :: Int))) >>= uncurry (writeArray v_faults)
                pure ()) (do
                v_smoothed <- liftIO ((liftA2 quot (liftA2 (+) (liftA2 (*) (((readIORef v_station) >>= readArray v_filtered)) (pure (3 :: Int))) (readIORef v_signal)) (pure (4 :: Int))) >>= newIORef)
                liftIO $ liftA2 (,) (readIORef v_station) (readIORef v_smoothed) >>= uncurry (writeArray v_filtered)
                v_state <- liftIO ((((readIORef v_station) >>= readArray v_state_at)) >>= newIORef)
                v_goal_state <- liftIO ((readIORef v_state) >>= newIORef)
                v_center <- liftIO ((((readIORef v_station) >>= readArray v_calibration)) >>= newIORef)
                ifIO (((liftA2 (==) (readIORef v_state) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>=) (readIORef v_smoothed) (liftA2 (+) (readIORef v_center) (pure (62 :: Int)))) else pure False)) (do
                  liftIO $ (pure (1 :: Int)) >>= writeIORef v_goal_state
                  pure ()) (do
                  ifIO (((liftA2 (==) (readIORef v_state) (pure (1 :: Int))) >>= \pass -> if pass then (liftA2 (>=) (readIORef v_smoothed) (liftA2 (+) (readIORef v_center) (pure (94 :: Int)))) else pure False)) (do
                    liftIO $ (pure (2 :: Int)) >>= writeIORef v_goal_state
                    pure ()) (do
                    ifIO (((liftA2 (==) (readIORef v_state) (pure (2 :: Int))) >>= \pass -> if pass then (liftA2 (<) (readIORef v_smoothed) (liftA2 (+) (readIORef v_center) (pure (75 :: Int)))) else pure False)) (do
                      liftIO $ (pure (1 :: Int)) >>= writeIORef v_goal_state
                      pure ()) (do
                      ifIO (((liftA2 (==) (readIORef v_state) (pure (1 :: Int))) >>= \pass -> if pass then (liftA2 (<) (readIORef v_smoothed) (liftA2 (+) (readIORef v_center) (pure (45 :: Int)))) else pure False)) (do
                        liftIO $ (pure (0 :: Int)) >>= writeIORef v_goal_state
                        pure ()) (do
                        pure ())
                      pure ())
                    pure ())
                  pure ())
                ifIO (liftA2 (/=) (readIORef v_state) (readIORef v_goal_state)) (do
                  v_timer <- liftIO ((liftA2 (+) (((readIORef v_station) >>= readArray v_persistence)) (pure (1 :: Int))) >>= newIORef)
                  liftIO $ liftA2 (,) (readIORef v_station) (readIORef v_timer) >>= uncurry (writeArray v_persistence)
                  ifIO (liftA2 (>=) (readIORef v_timer) (liftA2 (+) (pure (2 :: Int)) (liftA2 rem (readIORef v_station) (pure (5 :: Int))))) (do
                    liftIO $ liftA2 (,) (readIORef v_station) (readIORef v_goal_state) >>= uncurry (writeArray v_state_at)
                    liftIO $ liftA2 (,) (readIORef v_station) (pure (0 :: Int)) >>= uncurry (writeArray v_persistence)
                    liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (192 :: Int)) (readIORef v_t)) (liftA2 (*) (pure (3 :: Int)) (readIORef v_station))) (readIORef v_goal_state)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
                    pure ()) (do
                    pure ())
                  pure ()) (do
                  liftIO $ liftA2 (,) (readIORef v_station) (pure (0 :: Int)) >>= uncurry (writeArray v_persistence)
                  pure ())
                pure ())
              liftIO $ (liftA2 (+) (readIORef v_station) (pure (1 :: Int))) >>= writeIORef v_station
              pure ()
            liftIO $ (liftA2 (+) (readIORef v_t) (pure (1 :: Int))) >>= writeIORef v_t
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_station
          whileIO (liftA2 (<) (readIORef v_station) (pure (64 :: Int))) $ do
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_station) >>= readArray v_faults)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_station) >>= readArray v_filtered)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_station) (pure (1 :: Int))) >>= writeIORef v_station
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_installation) (pure (1 :: Int))) >>= writeIORef v_installation
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
