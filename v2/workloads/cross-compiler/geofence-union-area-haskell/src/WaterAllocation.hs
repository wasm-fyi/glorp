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
  v_change_head <- newArray (0, 256) 0 :: IO (IOUArray Int Int)
  v_event_next <- newArray (0, 1024) 0 :: IO (IOUArray Int Int)
  v_event_lower <- newArray (0, 1024) 0 :: IO (IOUArray Int Int)
  v_event_upper <- newArray (0, 1024) 0 :: IO (IOUArray Int Int)
  v_coverage_units <- newArray (0, 191) 0 :: IO (IOUArray Int Int)
  v_previous_mask <- newArray (0, 191) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_zone <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_zone) (pure (30 :: Int))) $ do
          v_x <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<=) (readIORef v_x) (pure (256 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_x) (pure (0 :: Int)) >>= uncurry (writeArray v_change_head)
            liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_x
          v_y <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_y) (pure (192 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_y) (pure (0 :: Int)) >>= uncurry (writeArray v_coverage_units)
            liftIO $ liftA2 (,) (readIORef v_y) (pure (0 :: Int)) >>= uncurry (writeArray v_previous_mask)
            liftIO $ (liftA2 (+) (readIORef v_y) (pure (1 :: Int))) >>= writeIORef v_y
          v_item <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_item) (pure (512 :: Int))) $ do
            v_left <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_item) (pure (73 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_item) (pure (17 :: Int))) (pure (47 :: Int)))) (liftA2 (*) (readIORef v_zone) (pure (37 :: Int)))) (pure (256 :: Int))) >>= newIORef)
            v_lower <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_item) (pure (31 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_item) (pure (19 :: Int))) (pure (13 :: Int)))) (liftA2 (*) (readIORef v_zone) (pure (71 :: Int)))) (pure (192 :: Int))) >>= newIORef)
            v_right <- liftIO ((liftA2 (+) (liftA2 (+) (readIORef v_left) (pure (1 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_item) (pure (19 :: Int))) (liftA2 (*) (readIORef v_zone) (pure (17 :: Int)))) (pure (27 :: Int)))) >>= newIORef)
            v_upper <- liftIO ((liftA2 (+) (liftA2 (+) (readIORef v_lower) (pure (1 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_item) (pure (83 :: Int))) (liftA2 (*) (readIORef v_zone) (pure (41 :: Int)))) (pure (19 :: Int)))) >>= newIORef)
            whenIO (liftA2 (>) (readIORef v_right) (pure (256 :: Int))) $ do
              liftIO $ (pure (256 :: Int)) >>= writeIORef v_right
            whenIO (liftA2 (>) (readIORef v_upper) (pure (192 :: Int))) $ do
              liftIO $ (pure (192 :: Int)) >>= writeIORef v_upper
            v_opening <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_item) (pure (2 :: Int))) (pure (1 :: Int))) >>= newIORef)
            v_closing <- liftIO ((liftA2 (+) (readIORef v_opening) (pure (1 :: Int))) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_opening) (((readIORef v_left) >>= readArray v_change_head)) >>= uncurry (writeArray v_event_next)
            liftIO $ liftA2 (,) (readIORef v_opening) (readIORef v_lower) >>= uncurry (writeArray v_event_lower)
            liftIO $ liftA2 (,) (readIORef v_opening) (readIORef v_upper) >>= uncurry (writeArray v_event_upper)
            liftIO $ liftA2 (,) (readIORef v_left) (readIORef v_opening) >>= uncurry (writeArray v_change_head)
            liftIO $ liftA2 (,) (readIORef v_closing) (((readIORef v_right) >>= readArray v_change_head)) >>= uncurry (writeArray v_event_next)
            liftIO $ liftA2 (,) (readIORef v_closing) (readIORef v_lower) >>= uncurry (writeArray v_event_lower)
            liftIO $ liftA2 (,) (readIORef v_closing) (readIORef v_upper) >>= uncurry (writeArray v_event_upper)
            liftIO $ liftA2 (,) (readIORef v_right) (readIORef v_closing) >>= uncurry (writeArray v_change_head)
            liftIO $ (liftA2 (+) (readIORef v_item) (pure (1 :: Int))) >>= writeIORef v_item
          v_area <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_perimeter <- liftIO ((pure (0 :: Int)) >>= newIORef)
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_x
          whileIO (liftA2 (<=) (readIORef v_x) (pure (256 :: Int))) $ do
            v_event_id <- liftIO ((((readIORef v_x) >>= readArray v_change_head)) >>= newIORef)
            whileIO (liftA2 (>) (readIORef v_event_id) (pure (0 :: Int))) $ do
              liftIO $ (((readIORef v_event_id) >>= readArray v_event_lower)) >>= writeIORef v_y
              v_upper <- liftIO ((((readIORef v_event_id) >>= readArray v_event_upper)) >>= newIORef)
              v_direction <- liftIO ((pure (1 :: Int)) >>= newIORef)
              whenIO (liftA2 (==) (liftA2 rem (readIORef v_event_id) (pure (2 :: Int))) (pure (0 :: Int))) $ do
                liftIO $ (fmap negate (pure (1 :: Int))) >>= writeIORef v_direction
              whileIO (liftA2 (<) (readIORef v_y) (readIORef v_upper)) $ do
                liftIO $ liftA2 (,) (readIORef v_y) (liftA2 (+) (((readIORef v_y) >>= readArray v_coverage_units)) (readIORef v_direction)) >>= uncurry (writeArray v_coverage_units)
                liftIO $ (liftA2 (+) (readIORef v_y) (pure (1 :: Int))) >>= writeIORef v_y
              liftIO $ (((readIORef v_event_id) >>= readArray v_event_next)) >>= writeIORef v_event_id
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_y
            v_below <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_y) (pure (192 :: Int))) $ do
              v_state <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whenIO (liftA2 (>) (((readIORef v_y) >>= readArray v_coverage_units)) (pure (0 :: Int))) $ do
                liftIO $ (pure (1 :: Int)) >>= writeIORef v_state
              whenIO (liftA2 (/=) (readIORef v_state) (readIORef v_below)) $ do
                liftIO $ (liftA2 (+) (readIORef v_perimeter) (pure (1 :: Int))) >>= writeIORef v_perimeter
              whenIO (liftA2 (/=) (readIORef v_state) (((readIORef v_y) >>= readArray v_previous_mask))) $ do
                liftIO $ (liftA2 (+) (readIORef v_perimeter) (pure (1 :: Int))) >>= writeIORef v_perimeter
              liftIO $ liftA2 (,) (readIORef v_y) (readIORef v_state) >>= uncurry (writeArray v_previous_mask)
              liftIO $ (readIORef v_state) >>= writeIORef v_below
              liftIO $ (liftA2 (+) (readIORef v_area) (readIORef v_state)) >>= writeIORef v_area
              liftIO $ (liftA2 (+) (readIORef v_y) (pure (1 :: Int))) >>= writeIORef v_y
            liftIO $ (liftA2 (+) (readIORef v_perimeter) (readIORef v_below)) >>= writeIORef v_perimeter
            liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_x
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_area) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_perimeter) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (liftA2 (+) (readIORef v_zone) (pure (1 :: Int))) >>= writeIORef v_zone
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
