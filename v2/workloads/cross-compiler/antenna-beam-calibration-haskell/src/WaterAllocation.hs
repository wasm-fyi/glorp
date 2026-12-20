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
  v_estimate <- newArray (0, 287) 0 :: IO (IOUArray Int Int)
  v_target_signal <- newArray (0, 287) 0 :: IO (IOUArray Int Int)
  v_diagonal <- newArray (0, 287) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_sweep_group <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_sweep_group) (pure (20 :: Int))) $ do
          v_cell <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_cell) (pure (288 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_cell) (liftA2 (+) (pure (900 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_cell) (pure (193 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_cell) (pure (19 :: Int))) (pure (37 :: Int)))) (liftA2 (*) (readIORef v_sweep_group) (pure (79 :: Int)))) (pure (2800 :: Int)))) >>= uncurry (writeArray v_target_signal)
            liftIO $ liftA2 (,) (readIORef v_cell) (liftA2 (+) (pure (15 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_cell) (pure (11 :: Int))) (readIORef v_sweep_group)) (pure (8 :: Int)))) >>= uncurry (writeArray v_diagonal)
            liftIO $ liftA2 (,) (readIORef v_cell) (pure (0 :: Int)) >>= uncurry (writeArray v_estimate)
            liftIO $ (liftA2 (+) (readIORef v_cell) (pure (1 :: Int))) >>= writeIORef v_cell
          v_pass_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_pass_id) (pure (40 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_cell
            whileIO (liftA2 (<) (readIORef v_cell) (pure (288 :: Int))) $ do
              v_residual <- liftIO ((liftA2 (*) (pure (32 :: Int)) (((readIORef v_cell) >>= readArray v_target_signal))) >>= newIORef)
              whenIO (liftA2 (>) (liftA2 rem (readIORef v_cell) (pure (24 :: Int))) (pure (0 :: Int))) $ do
                liftIO $ (liftA2 (+) (readIORef v_residual) (liftA2 (*) (pure (2 :: Int)) (((liftA2 (-) (readIORef v_cell) (pure (1 :: Int))) >>= readArray v_estimate)))) >>= writeIORef v_residual
              whenIO (liftA2 (<) (liftA2 rem (readIORef v_cell) (pure (24 :: Int))) (pure (23 :: Int))) $ do
                liftIO $ (liftA2 (+) (readIORef v_residual) (((liftA2 (+) (readIORef v_cell) (pure (1 :: Int))) >>= readArray v_estimate))) >>= writeIORef v_residual
              whenIO (liftA2 (>=) (readIORef v_cell) (pure (24 :: Int))) $ do
                liftIO $ (liftA2 (+) (readIORef v_residual) (liftA2 (*) (pure (3 :: Int)) (((liftA2 (-) (readIORef v_cell) (pure (24 :: Int))) >>= readArray v_estimate)))) >>= writeIORef v_residual
              whenIO (liftA2 (<) (readIORef v_cell) (pure (264 :: Int))) $ do
                liftIO $ (liftA2 (+) (readIORef v_residual) (liftA2 (*) (pure (2 :: Int)) (((liftA2 (+) (readIORef v_cell) (pure (24 :: Int))) >>= readArray v_estimate)))) >>= writeIORef v_residual
              v_coefficient <- liftIO ((((readIORef v_cell) >>= readArray v_diagonal)) >>= newIORef)
              liftIO $ liftA2 (,) (readIORef v_cell) (liftA2 quot (readIORef v_residual) (readIORef v_coefficient)) >>= uncurry (writeArray v_estimate)
              liftIO $ (liftA2 (+) (readIORef v_cell) (pure (1 :: Int))) >>= writeIORef v_cell
            liftIO $ (liftA2 (+) (readIORef v_pass_id) (pure (1 :: Int))) >>= writeIORef v_pass_id
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_cell
          whileIO (liftA2 (<) (readIORef v_cell) (pure (288 :: Int))) $ do
            v_residual <- liftIO ((liftA2 (*) (pure (32 :: Int)) (((readIORef v_cell) >>= readArray v_target_signal))) >>= newIORef)
            whenIO (liftA2 (>) (liftA2 rem (readIORef v_cell) (pure (24 :: Int))) (pure (0 :: Int))) $ do
              liftIO $ (liftA2 (+) (readIORef v_residual) (liftA2 (*) (pure (2 :: Int)) (((liftA2 (-) (readIORef v_cell) (pure (1 :: Int))) >>= readArray v_estimate)))) >>= writeIORef v_residual
            whenIO (liftA2 (<) (liftA2 rem (readIORef v_cell) (pure (24 :: Int))) (pure (23 :: Int))) $ do
              liftIO $ (liftA2 (+) (readIORef v_residual) (((liftA2 (+) (readIORef v_cell) (pure (1 :: Int))) >>= readArray v_estimate))) >>= writeIORef v_residual
            whenIO (liftA2 (>=) (readIORef v_cell) (pure (24 :: Int))) $ do
              liftIO $ (liftA2 (+) (readIORef v_residual) (liftA2 (*) (pure (3 :: Int)) (((liftA2 (-) (readIORef v_cell) (pure (24 :: Int))) >>= readArray v_estimate)))) >>= writeIORef v_residual
            whenIO (liftA2 (<) (readIORef v_cell) (pure (264 :: Int))) $ do
              liftIO $ (liftA2 (+) (readIORef v_residual) (liftA2 (*) (pure (2 :: Int)) (((liftA2 (+) (readIORef v_cell) (pure (24 :: Int))) >>= readArray v_estimate)))) >>= writeIORef v_residual
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_cell) >>= readArray v_estimate)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (liftA2 (-) (readIORef v_residual) (liftA2 (*) (((readIORef v_cell) >>= readArray v_diagonal)) (((readIORef v_cell) >>= readArray v_estimate)))) (pure (256 :: Int))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_cell) (pure (1 :: Int))) >>= writeIORef v_cell
          liftIO $ (liftA2 (+) (readIORef v_sweep_group) (pure (1 :: Int))) >>= writeIORef v_sweep_group
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
