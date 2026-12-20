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
  v_column_index <- newArray (0, 5119) 0 :: IO (IOUArray Int Int)
  v_matrix_entry <- newArray (0, 5119) 0 :: IO (IOUArray Int Int)
  v_row_starts <- newArray (0, 640) 0 :: IO (IOUArray Int Int)
  v_projection <- newArray (0, 639) 0 :: IO (IOUArray Int Int)
  v_estimate <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  v_gradient <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_frame <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_frame) (pure (18 :: Int))) $ do
          v_row <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_used <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_row) (pure (640 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_row) (readIORef v_used) >>= uncurry (writeArray v_row_starts)
            v_count <- liftIO ((liftA2 (+) (pure (2 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_row) (pure (19 :: Int))) (liftA2 (*) (readIORef v_frame) (pure (11 :: Int)))) (pure (7 :: Int)))) >>= newIORef)
            v_entry <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_entry) (readIORef v_count)) $ do
              liftIO $ liftA2 (,) (readIORef v_used) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_row) (pure (17 :: Int))) (liftA2 (*) (liftA2 (*) (readIORef v_entry) (readIORef v_entry)) (pure (23 :: Int)))) (liftA2 (*) (readIORef v_frame) (pure (7 :: Int)))) (pure (512 :: Int))) >>= uncurry (writeArray v_column_index)
              liftIO $ liftA2 (,) (readIORef v_used) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_row) (pure (13 :: Int))) (liftA2 (*) (readIORef v_entry) (pure (29 :: Int)))) (readIORef v_frame)) (pure (11 :: Int)))) >>= uncurry (writeArray v_matrix_entry)
              liftIO $ (liftA2 (+) (readIORef v_used) (pure (1 :: Int))) >>= writeIORef v_used
              liftIO $ (liftA2 (+) (readIORef v_entry) (pure (1 :: Int))) >>= writeIORef v_entry
            liftIO $ liftA2 (,) (readIORef v_row) (pure (0 :: Int)) >>= uncurry (writeArray v_projection)
            liftIO $ (liftA2 (+) (readIORef v_row) (pure (1 :: Int))) >>= writeIORef v_row
          liftIO $ liftA2 (,) (pure (640 :: Int)) (readIORef v_used) >>= uncurry (writeArray v_row_starts)
          v_column <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_column) (pure (512 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_column) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_column) (pure (97 :: Int))) (liftA2 (*) (readIORef v_frame) (pure (19 :: Int)))) (pure (251 :: Int))) >>= uncurry (writeArray v_estimate)
            liftIO $ liftA2 (,) (readIORef v_column) (pure (0 :: Int)) >>= uncurry (writeArray v_gradient)
            liftIO $ (liftA2 (+) (readIORef v_column) (pure (1 :: Int))) >>= writeIORef v_column
          v_iteration <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_iteration) (pure (24 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_row
            whileIO (liftA2 (<) (readIORef v_row) (pure (640 :: Int))) $ do
              v_entry <- liftIO ((((readIORef v_row) >>= readArray v_row_starts)) >>= newIORef)
              v_end_row <- liftIO ((((liftA2 (+) (readIORef v_row) (pure (1 :: Int))) >>= readArray v_row_starts)) >>= newIORef)
              v_s <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whileIO (liftA2 (<) (readIORef v_entry) (readIORef v_end_row)) $ do
                liftIO $ (((readIORef v_entry) >>= readArray v_column_index)) >>= writeIORef v_column
                liftIO $ (liftA2 (+) (readIORef v_s) (liftA2 (*) (((readIORef v_entry) >>= readArray v_matrix_entry)) (((readIORef v_column) >>= readArray v_estimate)))) >>= writeIORef v_s
                liftIO $ (liftA2 (+) (readIORef v_entry) (pure (1 :: Int))) >>= writeIORef v_entry
              liftIO $ liftA2 (,) (readIORef v_row) (liftA2 (*) (readIORef v_s) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (readIORef v_row) (pure (5 :: Int))))) >>= uncurry (writeArray v_projection)
              liftIO $ (liftA2 (+) (readIORef v_row) (pure (1 :: Int))) >>= writeIORef v_row
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_row
            whileIO (liftA2 (<) (readIORef v_row) (pure (640 :: Int))) $ do
              v_entry <- liftIO ((((readIORef v_row) >>= readArray v_row_starts)) >>= newIORef)
              v_end_row <- liftIO ((((liftA2 (+) (readIORef v_row) (pure (1 :: Int))) >>= readArray v_row_starts)) >>= newIORef)
              whileIO (liftA2 (<) (readIORef v_entry) (readIORef v_end_row)) $ do
                liftIO $ (((readIORef v_entry) >>= readArray v_column_index)) >>= writeIORef v_column
                liftIO $ liftA2 (,) (readIORef v_column) (liftA2 (+) (((readIORef v_column) >>= readArray v_gradient)) (liftA2 (*) (((readIORef v_entry) >>= readArray v_matrix_entry)) (((readIORef v_row) >>= readArray v_projection)))) >>= uncurry (writeArray v_gradient)
                liftIO $ (liftA2 (+) (readIORef v_entry) (pure (1 :: Int))) >>= writeIORef v_entry
              liftIO $ (liftA2 (+) (readIORef v_row) (pure (1 :: Int))) >>= writeIORef v_row
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_column
            whileIO (liftA2 (<) (readIORef v_column) (pure (512 :: Int))) $ do
              v_corrected <- liftIO ((liftA2 (+) (((readIORef v_column) >>= readArray v_gradient)) (liftA2 (*) (pure (97 :: Int)) (((readIORef v_column) >>= readArray v_estimate)))) >>= newIORef)
              liftIO $ liftA2 (,) (readIORef v_column) (liftA2 rem (liftA2 (+) (liftA2 quot (readIORef v_corrected) (pure (37 :: Int))) (liftA2 (*) (readIORef v_column) (pure (17 :: Int)))) (pure (251 :: Int))) >>= uncurry (writeArray v_estimate)
              liftIO $ liftA2 (,) (readIORef v_column) (pure (0 :: Int)) >>= uncurry (writeArray v_gradient)
              liftIO $ (liftA2 (+) (readIORef v_column) (pure (1 :: Int))) >>= writeIORef v_column
            liftIO $ (liftA2 (+) (readIORef v_iteration) (pure (1 :: Int))) >>= writeIORef v_iteration
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_column
          whileIO (liftA2 (<) (readIORef v_column) (pure (512 :: Int))) $ do
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_column) >>= readArray v_estimate)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_column) (pure (1 :: Int))) >>= writeIORef v_column
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_row
          whileIO (liftA2 (<) (readIORef v_row) (pure (640 :: Int))) $ do
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_row) >>= readArray v_projection)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_row) (pure (1 :: Int))) >>= writeIORef v_row
          liftIO $ (liftA2 (+) (readIORef v_frame) (pure (1 :: Int))) >>= writeIORef v_frame
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
