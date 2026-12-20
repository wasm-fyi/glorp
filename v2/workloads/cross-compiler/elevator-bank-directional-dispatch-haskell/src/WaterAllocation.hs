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
  v_floor_at <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  v_ready_at <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  v_trip_up <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_shift <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_shift) (pure (37 :: Int))) $ do
          v_car <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_car) (pure (12 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_car) (pure (0 :: Int)) >>= uncurry (writeArray v_ready_at)
            liftIO $ liftA2 (,) (readIORef v_car) (pure (0 :: Int)) >>= uncurry (writeArray v_trip_up)
            liftIO $ (liftA2 (+) (readIORef v_car) (pure (1 :: Int))) >>= writeIORef v_car
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_car
          whileIO (liftA2 (<) (readIORef v_car) (pure (12 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_car) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_car) (pure (19 :: Int))) (readIORef v_shift)) (pure (46 :: Int))) >>= uncurry (writeArray v_floor_at)
            liftIO $ (liftA2 (+) (readIORef v_car) (pure (1 :: Int))) >>= writeIORef v_car
          v_request <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_request) (pure (950 :: Int))) $ do
            v_time_slot <- liftIO ((liftA2 quot (readIORef v_request) (pure (8 :: Int))) >>= newIORef)
            v_from_floor <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_request) (pure (29 :: Int))) (liftA2 quot (readIORef v_request) (pure (11 :: Int)))) (liftA2 (*) (pure (13 :: Int)) (readIORef v_shift))) (pure (46 :: Int))) >>= newIORef)
            v_to_floor <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_request) (pure (11 :: Int))) (liftA2 (*) (pure (5 :: Int)) (liftA2 quot (readIORef v_request) (pure (7 :: Int))))) (readIORef v_shift)) (pure (46 :: Int))) >>= newIORef)
            v_upward <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whenIO (liftA2 (>) (readIORef v_to_floor) (readIORef v_from_floor)) $ do
              liftIO $ (pure (1 :: Int)) >>= writeIORef v_upward
            v_best <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_minimum <- liftIO ((pure (1000000 :: Int)) >>= newIORef)
            v_best_board <- liftIO ((pure (0 :: Int)) >>= newIORef)
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_car
            whileIO (liftA2 (<) (readIORef v_car) (pure (12 :: Int))) $ do
              v_board <- liftIO ((readIORef v_time_slot) >>= newIORef)
              whenIO (liftA2 (>) (((readIORef v_car) >>= readArray v_ready_at)) (readIORef v_board)) $ do
                liftIO $ (((readIORef v_car) >>= readArray v_ready_at)) >>= writeIORef v_board
              v_travel <- liftIO ((liftA2 (-) (((readIORef v_car) >>= readArray v_floor_at)) (readIORef v_from_floor)) >>= newIORef)
              whenIO (liftA2 (<) (readIORef v_travel) (pure (0 :: Int))) $ do
                liftIO $ (fmap negate (readIORef v_travel)) >>= writeIORef v_travel
              liftIO $ (liftA2 (+) (readIORef v_board) (readIORef v_travel)) >>= writeIORef v_board
              v_cost <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_board) (pure (5 :: Int))) (liftA2 (*) (readIORef v_travel) (pure (2 :: Int)))) >>= newIORef)
              whenIO (liftA2 (/=) (((readIORef v_car) >>= readArray v_trip_up)) (readIORef v_upward)) $ do
                liftIO $ (liftA2 (+) (readIORef v_cost) (pure (11 :: Int))) >>= writeIORef v_cost
              whenIO (liftA2 (<) (readIORef v_cost) (readIORef v_minimum)) $ do
                liftIO $ (readIORef v_cost) >>= writeIORef v_minimum
                liftIO $ (readIORef v_car) >>= writeIORef v_best
                liftIO $ (readIORef v_board) >>= writeIORef v_best_board
              liftIO $ (liftA2 (+) (readIORef v_car) (pure (1 :: Int))) >>= writeIORef v_car
            v_ride <- liftIO ((liftA2 (-) (readIORef v_to_floor) (readIORef v_from_floor)) >>= newIORef)
            whenIO (liftA2 (<) (readIORef v_ride) (pure (0 :: Int))) $ do
              liftIO $ (fmap negate (readIORef v_ride)) >>= writeIORef v_ride
            liftIO $ liftA2 (,) (readIORef v_best) (liftA2 (+) (liftA2 (+) (readIORef v_best_board) (readIORef v_ride)) (pure (3 :: Int))) >>= uncurry (writeArray v_ready_at)
            liftIO $ liftA2 (,) (readIORef v_best) (readIORef v_to_floor) >>= uncurry (writeArray v_floor_at)
            liftIO $ liftA2 (,) (readIORef v_best) (readIORef v_upward) >>= uncurry (writeArray v_trip_up)
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (liftA2 (-) (readIORef v_best_board) (readIORef v_time_slot)) (liftA2 (*) (pure (73 :: Int)) (readIORef v_best))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_request) (pure (1 :: Int))) >>= writeIORef v_request
          liftIO $ (liftA2 (+) (readIORef v_shift) (pure (1 :: Int))) >>= writeIORef v_shift
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
