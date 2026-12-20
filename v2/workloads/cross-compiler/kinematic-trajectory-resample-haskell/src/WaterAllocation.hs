{-# LANGUAGE ForeignFunctionInterface #-}

module WaterAllocation where

import Control.Applicative (liftA2)
import Control.Monad (void, when)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Except (runExceptT, throwE)
import Data.Array.IO (IOUArray, newArray, readArray, writeArray)
import Data.IORef
import Data.Word (Word32)
import System.Mem (performGC)

foreign export ccall benchmark :: IO Word32
benchmark :: IO Word32
benchmark = do
  result <- runApplication
  result `seq` performGC
  pure (fromIntegral result)

runApplication :: IO Int
runApplication = do
  v_timestamps <- newArray (0, 191) 0 :: IO (IOUArray Int Int)
  v_positions <- newArray (0, 191) 0 :: IO (IOUArray Int Int)
  v_tangent <- newArray (0, 191) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_shaft <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_shaft) (pure (36 :: Int))) $ do
          v_tick <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_value <- liftIO ((pure (2048 :: Int)) >>= newIORef)
          v_point <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_point) (pure (192 :: Int))) $ do
            liftIO $ (liftA2 (+) (liftA2 (+) (readIORef v_tick) (pure (4 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_point) (pure (41 :: Int))) (liftA2 (*) (readIORef v_shaft) (pure (29 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_point) (pure (17 :: Int))) (pure (11 :: Int)))) (pure (17 :: Int)))) >>= writeIORef v_tick
            v_speed <- liftIO ((liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_point) (pure (17 :: Int))) (liftA2 (*) (readIORef v_shaft) (pure (31 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_point) (pure (23 :: Int))) (pure (7 :: Int)))) (pure (71 :: Int))) (pure (30 :: Int))) >>= newIORef)
            liftIO $ (liftA2 (+) (readIORef v_value) (readIORef v_speed)) >>= writeIORef v_value
            liftIO $ liftA2 (,) (readIORef v_point) (readIORef v_tick) >>= uncurry (writeArray v_timestamps)
            liftIO $ liftA2 (,) (readIORef v_point) (readIORef v_value) >>= uncurry (writeArray v_positions)
            liftIO $ liftA2 (,) (readIORef v_point) (pure (0 :: Int)) >>= uncurry (writeArray v_tangent)
            liftIO $ (liftA2 (+) (readIORef v_point) (pure (1 :: Int))) >>= writeIORef v_point
          liftIO $ (pure (1 :: Int)) >>= writeIORef v_point
          whileIO (liftA2 (<) (readIORef v_point) (pure (191 :: Int))) $ do
            v_left <- liftIO ((liftA2 (-) (((readIORef v_point) >>= readArray v_positions)) (((liftA2 (-) (readIORef v_point) (pure (1 :: Int))) >>= readArray v_positions))) >>= newIORef)
            v_right <- liftIO ((liftA2 (-) (((liftA2 (+) (readIORef v_point) (pure (1 :: Int))) >>= readArray v_positions)) (((readIORef v_point) >>= readArray v_positions))) >>= newIORef)
            whenIO (liftA2 (>) (liftA2 (*) (readIORef v_left) (readIORef v_right)) (pure (0 :: Int))) $ do
              v_dtl <- liftIO ((liftA2 (-) (((readIORef v_point) >>= readArray v_timestamps)) (((liftA2 (-) (readIORef v_point) (pure (1 :: Int))) >>= readArray v_timestamps))) >>= newIORef)
              v_dtr <- liftIO ((liftA2 (-) (((liftA2 (+) (readIORef v_point) (pure (1 :: Int))) >>= readArray v_timestamps)) (((readIORef v_point) >>= readArray v_timestamps))) >>= newIORef)
              liftIO $ liftA2 (,) (readIORef v_point) (liftA2 quot (liftA2 (*) (liftA2 (+) (readIORef v_left) (readIORef v_right)) (pure (64 :: Int))) (liftA2 (+) (readIORef v_dtl) (readIORef v_dtr))) >>= uncurry (writeArray v_tangent)
              v_low <- liftIO ((liftA2 quot (liftA2 (*) (readIORef v_left) (pure (64 :: Int))) (readIORef v_dtl)) >>= newIORef)
              v_high <- liftIO ((liftA2 quot (liftA2 (*) (readIORef v_right) (pure (64 :: Int))) (readIORef v_dtr)) >>= newIORef)
              whenIO (liftA2 (<) (readIORef v_low) (pure (0 :: Int))) $ do
                liftIO $ (liftA2 (-) (pure (0 :: Int)) (readIORef v_low)) >>= writeIORef v_low
              whenIO (liftA2 (<) (readIORef v_high) (pure (0 :: Int))) $ do
                liftIO $ (liftA2 (-) (pure (0 :: Int)) (readIORef v_high)) >>= writeIORef v_high
              whenIO (liftA2 (<) (readIORef v_high) (readIORef v_low)) $ do
                liftIO $ (readIORef v_high) >>= writeIORef v_low
              whenIO (liftA2 (>) (((readIORef v_point) >>= readArray v_tangent)) (liftA2 (*) (pure (2 :: Int)) (readIORef v_low))) $ do
                liftIO $ liftA2 (,) (readIORef v_point) (liftA2 (*) (pure (2 :: Int)) (readIORef v_low)) >>= uncurry (writeArray v_tangent)
              whenIO (liftA2 (<) (((readIORef v_point) >>= readArray v_tangent)) (liftA2 (-) (pure (0 :: Int)) (liftA2 (*) (pure (2 :: Int)) (readIORef v_low)))) $ do
                liftIO $ liftA2 (,) (readIORef v_point) (liftA2 (-) (pure (0 :: Int)) (liftA2 (*) (pure (2 :: Int)) (readIORef v_low))) >>= uncurry (writeArray v_tangent)
            liftIO $ (liftA2 (+) (readIORef v_point) (pure (1 :: Int))) >>= writeIORef v_point
          v_span <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_filtered <- liftIO ((((pure (0 :: Int)) >>= readArray v_positions)) >>= newIORef)
          v_previous <- liftIO ((((pure (0 :: Int)) >>= readArray v_positions)) >>= newIORef)
          v_last_slope <- liftIO ((pure (0 :: Int)) >>= newIORef)
          liftIO $ (((pure (0 :: Int)) >>= readArray v_timestamps)) >>= writeIORef v_tick
          whileIO (liftA2 (<) (readIORef v_tick) (((pure (191 :: Int)) >>= readArray v_timestamps))) $ do
            whileIO (liftA2 (<=) (((liftA2 (+) (readIORef v_span) (pure (1 :: Int))) >>= readArray v_timestamps)) (readIORef v_tick)) $ do
              liftIO $ (liftA2 (+) (readIORef v_span) (pure (1 :: Int))) >>= writeIORef v_span
            v_interval <- liftIO ((liftA2 (-) (((liftA2 (+) (readIORef v_span) (pure (1 :: Int))) >>= readArray v_timestamps)) (((readIORef v_span) >>= readArray v_timestamps))) >>= newIORef)
            v_offset <- liftIO ((liftA2 quot (liftA2 (*) (liftA2 (-) (readIORef v_tick) (((readIORef v_span) >>= readArray v_timestamps))) (pure (64 :: Int))) (readIORef v_interval)) >>= newIORef)
            v_t2 <- liftIO ((liftA2 quot (liftA2 (*) (readIORef v_offset) (readIORef v_offset)) (pure (64 :: Int))) >>= newIORef)
            v_t3 <- liftIO ((liftA2 quot (liftA2 (*) (readIORef v_t2) (readIORef v_offset)) (pure (64 :: Int))) >>= newIORef)
            v_a <- liftIO ((liftA2 (+) (liftA2 (-) (liftA2 (*) (pure (2 :: Int)) (readIORef v_t3)) (liftA2 (*) (pure (3 :: Int)) (readIORef v_t2))) (pure (64 :: Int))) >>= newIORef)
            v_b <- liftIO ((liftA2 (+) (liftA2 (-) (readIORef v_t3) (liftA2 (*) (pure (2 :: Int)) (readIORef v_t2))) (readIORef v_offset)) >>= newIORef)
            v_c <- liftIO ((liftA2 (-) (liftA2 (*) (pure (3 :: Int)) (readIORef v_t2)) (liftA2 (*) (pure (2 :: Int)) (readIORef v_t3))) >>= newIORef)
            v_d <- liftIO ((liftA2 (-) (readIORef v_t3) (readIORef v_t2)) >>= newIORef)
            v_left_slope <- liftIO ((liftA2 quot (liftA2 (*) (((readIORef v_span) >>= readArray v_tangent)) (readIORef v_interval)) (pure (64 :: Int))) >>= newIORef)
            v_right_slope <- liftIO ((liftA2 quot (liftA2 (*) (((liftA2 (+) (readIORef v_span) (pure (1 :: Int))) >>= readArray v_tangent)) (readIORef v_interval)) (pure (64 :: Int))) >>= newIORef)
            liftIO $ (liftA2 quot (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_a) (((readIORef v_span) >>= readArray v_positions))) (liftA2 (*) (readIORef v_b) (readIORef v_left_slope))) (liftA2 (*) (readIORef v_c) (((liftA2 (+) (readIORef v_span) (pure (1 :: Int))) >>= readArray v_positions)))) (liftA2 (*) (readIORef v_d) (readIORef v_right_slope))) (pure (64 :: Int))) >>= writeIORef v_value
            liftIO $ (liftA2 quot (liftA2 (+) (liftA2 (*) (pure (3 :: Int)) (readIORef v_filtered)) (readIORef v_value)) (pure (4 :: Int))) >>= writeIORef v_filtered
            v_slope <- liftIO ((liftA2 (-) (readIORef v_filtered) (readIORef v_previous)) >>= newIORef)
            v_acceleration <- liftIO ((liftA2 (-) (readIORef v_slope) (readIORef v_last_slope)) >>= newIORef)
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (liftA2 (+) (pure (8192 :: Int)) (liftA2 (*) (readIORef v_filtered) (pure (2 :: Int)))) (readIORef v_acceleration)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (readIORef v_filtered) >>= writeIORef v_previous
            liftIO $ (readIORef v_slope) >>= writeIORef v_last_slope
            liftIO $ (liftA2 (+) (readIORef v_tick) (pure (3 :: Int))) >>= writeIORef v_tick
          liftIO $ (liftA2 (+) (readIORef v_shaft) (pure (1 :: Int))) >>= writeIORef v_shaft
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
