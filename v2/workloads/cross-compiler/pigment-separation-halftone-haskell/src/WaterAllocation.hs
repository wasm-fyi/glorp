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
  v_current_error <- newArray (0, 99) 0 :: IO (IOUArray Int Int)
  v_next_error <- newArray (0, 99) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_plate <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_plate) (pure (16 :: Int))) $ do
          v_pad <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_pad) (pure (100 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_pad) (pure (0 :: Int)) >>= uncurry (writeArray v_current_error)
            liftIO $ (liftA2 (+) (readIORef v_pad) (pure (1 :: Int))) >>= writeIORef v_pad
          v_row <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_row) (pure (86 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_pad
            whileIO (liftA2 (<) (readIORef v_pad) (pure (100 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_pad) (pure (0 :: Int)) >>= uncurry (writeArray v_next_error)
              liftIO $ (liftA2 (+) (readIORef v_pad) (pure (1 :: Int))) >>= writeIORef v_pad
            v_x <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_direction <- liftIO ((pure (1 :: Int)) >>= newIORef)
            whenIO (liftA2 (==) (liftA2 rem (readIORef v_row) (pure (2 :: Int))) (pure (1 :: Int))) $ do
              liftIO $ (fmap negate (pure (1 :: Int))) >>= writeIORef v_direction
            v_density <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_x) (pure (96 :: Int))) $ do
              v_col <- liftIO ((liftA2 (+) (readIORef v_x) (pure (2 :: Int))) >>= newIORef)
              whenIO (liftA2 (<) (readIORef v_direction) (pure (0 :: Int))) $ do
                liftIO $ (liftA2 (-) (pure (97 :: Int)) (readIORef v_x)) >>= writeIORef v_col
              v_target <- liftIO ((liftA2 (+) (pure (172 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (103 :: Int)) (readIORef v_col)) (liftA2 (*) (pure (131 :: Int)) (readIORef v_row))) (liftA2 (*) (pure (97 :: Int)) (readIORef v_plate))) (liftA2 (*) (readIORef v_col) (readIORef v_row))) (pure (682 :: Int)))) >>= newIORef)
              v_corrected <- liftIO ((liftA2 (+) (readIORef v_target) (liftA2 quot (((readIORef v_col) >>= readArray v_current_error)) (pure (16 :: Int)))) >>= newIORef)
              v_dot_level <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whenIO (liftA2 (>) (readIORef v_corrected) (pure (500 :: Int))) $ do
                liftIO $ (pure (1000 :: Int)) >>= writeIORef v_dot_level
                liftIO $ (liftA2 (+) (liftA2 (+) (readIORef v_density) (pure (1 :: Int))) (liftA2 rem (readIORef v_col) (pure (7 :: Int)))) >>= writeIORef v_density
              v_error_value <- liftIO ((liftA2 (-) (readIORef v_corrected) (readIORef v_dot_level)) >>= newIORef)
              liftIO $ liftA2 (,) (liftA2 (+) (readIORef v_col) (readIORef v_direction)) (liftA2 (+) (((liftA2 (+) (readIORef v_col) (readIORef v_direction)) >>= readArray v_current_error)) (liftA2 (*) (pure (7 :: Int)) (readIORef v_error_value))) >>= uncurry (writeArray v_current_error)
              liftIO $ liftA2 (,) (liftA2 (-) (readIORef v_col) (readIORef v_direction)) (liftA2 (+) (((liftA2 (-) (readIORef v_col) (readIORef v_direction)) >>= readArray v_next_error)) (liftA2 (*) (pure (3 :: Int)) (readIORef v_error_value))) >>= uncurry (writeArray v_next_error)
              liftIO $ liftA2 (,) (readIORef v_col) (liftA2 (+) (((readIORef v_col) >>= readArray v_next_error)) (liftA2 (*) (pure (5 :: Int)) (readIORef v_error_value))) >>= uncurry (writeArray v_next_error)
              liftIO $ liftA2 (,) (liftA2 (+) (readIORef v_col) (readIORef v_direction)) (liftA2 (+) (((liftA2 (+) (readIORef v_col) (readIORef v_direction)) >>= readArray v_next_error)) (readIORef v_error_value)) >>= uncurry (writeArray v_next_error)
              liftIO $ (liftA2 (+) (readIORef v_x) (pure (1 :: Int))) >>= writeIORef v_x
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_pad
            whileIO (liftA2 (<) (readIORef v_pad) (pure (100 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_pad) (((readIORef v_pad) >>= readArray v_next_error)) >>= uncurry (writeArray v_current_error)
              liftIO $ (liftA2 (+) (readIORef v_pad) (pure (1 :: Int))) >>= writeIORef v_pad
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_density) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_row) (pure (1 :: Int))) >>= writeIORef v_row
          liftIO $ (liftA2 (+) (readIORef v_plate) (pure (1 :: Int))) >>= writeIORef v_plate
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
