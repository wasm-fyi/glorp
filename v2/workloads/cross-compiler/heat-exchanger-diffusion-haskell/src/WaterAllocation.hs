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
  v_temperatures <- newArray (0, 2303) 0 :: IO (IOUArray Int Int)
  v_next_temperature <- newArray (0, 2303) 0 :: IO (IOUArray Int Int)
  v_conductivity <- newArray (0, 2303) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_experiment <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_experiment) (pure (18 :: Int))) $ do
          v_cell <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_cell) (pure (2304 :: Int))) $ do
            v_x <- liftIO ((liftA2 rem (readIORef v_cell) (pure (48 :: Int))) >>= newIORef)
            v_y <- liftIO ((liftA2 quot (readIORef v_cell) (pure (48 :: Int))) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_cell) (liftA2 (+) (pure (1150 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_x) (pure (19 :: Int))) (liftA2 (*) (readIORef v_y) (pure (31 :: Int)))) (liftA2 (*) (readIORef v_experiment) (pure (37 :: Int)))) (pure (630 :: Int)))) >>= uncurry (writeArray v_temperatures)
            liftIO $ liftA2 (,) (readIORef v_cell) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (liftA2 quot (readIORef v_x) (pure (7 :: Int))) (liftA2 quot (readIORef v_y) (pure (5 :: Int)))) (readIORef v_experiment)) (pure (4 :: Int)))) >>= uncurry (writeArray v_conductivity)
            liftIO $ (liftA2 (+) (readIORef v_cell) (pure (1 :: Int))) >>= writeIORef v_cell
            pure ()
          v_tick <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_tick) (pure (32 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_cell
            whileIO (liftA2 (<) (readIORef v_cell) (pure (2304 :: Int))) $ do
              v_x <- liftIO ((liftA2 rem (readIORef v_cell) (pure (48 :: Int))) >>= newIORef)
              v_y <- liftIO ((liftA2 quot (readIORef v_cell) (pure (48 :: Int))) >>= newIORef)
              v_here <- liftIO ((((readIORef v_cell) >>= readArray v_temperatures)) >>= newIORef)
              v_update <- liftIO ((pure (0 :: Int)) >>= newIORef)
              ifIO (liftA2 (>) (readIORef v_x) (pure (0 :: Int))) (do
                v_conduct <- liftIO ((liftA2 (+) (((readIORef v_cell) >>= readArray v_conductivity)) (((liftA2 (-) (readIORef v_cell) (pure (1 :: Int))) >>= readArray v_conductivity))) >>= newIORef)
                liftIO $ (liftA2 (+) (readIORef v_update) (liftA2 (*) (readIORef v_conduct) (liftA2 (-) (((liftA2 (-) (readIORef v_cell) (pure (1 :: Int))) >>= readArray v_temperatures)) (readIORef v_here)))) >>= writeIORef v_update
                pure ()) (do
                liftIO $ (liftA2 (+) (readIORef v_update) (liftA2 (*) (pure (3 :: Int)) (liftA2 (-) (pure (500 :: Int)) (readIORef v_here)))) >>= writeIORef v_update
                pure ())
              ifIO (liftA2 (<) (readIORef v_x) (pure (47 :: Int))) (do
                v_conduct <- liftIO ((liftA2 (+) (((readIORef v_cell) >>= readArray v_conductivity)) (((liftA2 (+) (readIORef v_cell) (pure (1 :: Int))) >>= readArray v_conductivity))) >>= newIORef)
                liftIO $ (liftA2 (+) (readIORef v_update) (liftA2 (*) (readIORef v_conduct) (liftA2 (-) (((liftA2 (+) (readIORef v_cell) (pure (1 :: Int))) >>= readArray v_temperatures)) (readIORef v_here)))) >>= writeIORef v_update
                pure ()) (do
                liftIO $ (liftA2 (+) (readIORef v_update) (liftA2 (*) (pure (3 :: Int)) (liftA2 (-) (pure (800 :: Int)) (readIORef v_here)))) >>= writeIORef v_update
                pure ())
              ifIO (liftA2 (>) (readIORef v_y) (pure (0 :: Int))) (do
                v_conduct <- liftIO ((liftA2 (+) (((readIORef v_cell) >>= readArray v_conductivity)) (((liftA2 (-) (readIORef v_cell) (pure (48 :: Int))) >>= readArray v_conductivity))) >>= newIORef)
                liftIO $ (liftA2 (+) (readIORef v_update) (liftA2 (*) (readIORef v_conduct) (liftA2 (-) (((liftA2 (-) (readIORef v_cell) (pure (48 :: Int))) >>= readArray v_temperatures)) (readIORef v_here)))) >>= writeIORef v_update
                pure ()) (do
                liftIO $ (liftA2 (+) (readIORef v_update) (liftA2 (*) (pure (2 :: Int)) (liftA2 (-) (liftA2 (+) (pure (3200 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_tick) (readIORef v_experiment)) (liftA2 (*) (readIORef v_x) (pure (31 :: Int)))) (pure (440 :: Int)))) (readIORef v_here)))) >>= writeIORef v_update
                pure ())
              ifIO (liftA2 (<) (readIORef v_y) (pure (47 :: Int))) (do
                v_conduct <- liftIO ((liftA2 (+) (((readIORef v_cell) >>= readArray v_conductivity)) (((liftA2 (+) (readIORef v_cell) (pure (48 :: Int))) >>= readArray v_conductivity))) >>= newIORef)
                liftIO $ (liftA2 (+) (readIORef v_update) (liftA2 (*) (readIORef v_conduct) (liftA2 (-) (((liftA2 (+) (readIORef v_cell) (pure (48 :: Int))) >>= readArray v_temperatures)) (readIORef v_here)))) >>= writeIORef v_update
                pure ()) (do
                liftIO $ (liftA2 (+) (readIORef v_update) (liftA2 (*) (pure (2 :: Int)) (liftA2 (-) (liftA2 (+) (pure (2940 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_x) (readIORef v_experiment)) (liftA2 (*) (readIORef v_tick) (pure (17 :: Int)))) (pure (390 :: Int)))) (readIORef v_here)))) >>= writeIORef v_update
                pure ())
              liftIO $ liftA2 (,) (readIORef v_cell) (liftA2 (+) (readIORef v_here) (liftA2 quot (readIORef v_update) (pure (40 :: Int)))) >>= uncurry (writeArray v_next_temperature)
              liftIO $ (liftA2 (+) (readIORef v_cell) (pure (1 :: Int))) >>= writeIORef v_cell
              pure ()
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_cell
            whileIO (liftA2 (<) (readIORef v_cell) (pure (2304 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_cell) (((readIORef v_cell) >>= readArray v_next_temperature)) >>= uncurry (writeArray v_temperatures)
              liftIO $ (liftA2 (+) (readIORef v_cell) (pure (1 :: Int))) >>= writeIORef v_cell
              pure ()
            liftIO $ (liftA2 (+) (readIORef v_tick) (pure (1 :: Int))) >>= writeIORef v_tick
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_cell
          whileIO (liftA2 (<) (readIORef v_cell) (pure (2304 :: Int))) $ do
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_cell) >>= readArray v_temperatures)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_cell) (pure (1 :: Int))) >>= writeIORef v_cell
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_experiment) (pure (1 :: Int))) >>= writeIORef v_experiment
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
