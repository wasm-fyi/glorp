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
  v_optimal <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  v_next_cost <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  v_merged_map <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_project <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_project) (pure (48 :: Int))) $ do
          v_subset <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_subset) (pure (512 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_subset) (pure (20000 :: Int)) >>= uncurry (writeArray v_optimal)
            liftIO $ (liftA2 (+) (readIORef v_subset) (pure (1 :: Int))) >>= writeIORef v_subset
          liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray v_optimal)
          v_worker <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_worker) (pure (57 :: Int))) $ do
            v_skills <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_worker) (pure (53 :: Int))) (liftA2 (*) (readIORef v_project) (pure (31 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_worker) (pure (11 :: Int))) (pure (173 :: Int)))) (pure (512 :: Int))) >>= newIORef)
            v_charge <- liftIO ((liftA2 (+) (pure (31 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_worker) (pure (71 :: Int))) (liftA2 (*) (readIORef v_project) (pure (13 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_worker) (pure (5 :: Int))) (pure (19 :: Int)))) (pure (877 :: Int)))) >>= newIORef)
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_subset
            whileIO (liftA2 (<) (readIORef v_subset) (pure (512 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_subset) (((readIORef v_subset) >>= readArray v_optimal)) >>= uncurry (writeArray v_next_cost)
              liftIO $ (liftA2 (+) (readIORef v_subset) (pure (1 :: Int))) >>= writeIORef v_subset
            liftIO $ liftA2 (,) (pure (0 :: Int)) (readIORef v_skills) >>= uncurry (writeArray v_merged_map)
            v_stride <- liftIO ((pure (1 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_stride) (pure (512 :: Int))) $ do
              v_added <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whenIO (liftA2 (==) (liftA2 rem (liftA2 quot (readIORef v_skills) (readIORef v_stride)) (pure (2 :: Int))) (pure (0 :: Int))) $ do
                liftIO $ (readIORef v_stride) >>= writeIORef v_added
              liftIO $ (pure (0 :: Int)) >>= writeIORef v_subset
              whileIO (liftA2 (<) (readIORef v_subset) (readIORef v_stride)) $ do
                liftIO $ liftA2 (,) (liftA2 (+) (readIORef v_subset) (readIORef v_stride)) (liftA2 (+) (((readIORef v_subset) >>= readArray v_merged_map)) (readIORef v_added)) >>= uncurry (writeArray v_merged_map)
                liftIO $ (liftA2 (+) (readIORef v_subset) (pure (1 :: Int))) >>= writeIORef v_subset
              liftIO $ (liftA2 (*) (readIORef v_stride) (pure (2 :: Int))) >>= writeIORef v_stride
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_subset
            whileIO (liftA2 (<) (readIORef v_subset) (pure (512 :: Int))) $ do
              v_merged <- liftIO ((((readIORef v_subset) >>= readArray v_merged_map)) >>= newIORef)
              v_quote <- liftIO ((liftA2 (+) (((readIORef v_subset) >>= readArray v_optimal)) (readIORef v_charge)) >>= newIORef)
              whenIO (liftA2 (<) (readIORef v_quote) (((readIORef v_merged) >>= readArray v_next_cost))) $ do
                liftIO $ liftA2 (,) (readIORef v_merged) (readIORef v_quote) >>= uncurry (writeArray v_next_cost)
              liftIO $ (liftA2 (+) (readIORef v_subset) (pure (1 :: Int))) >>= writeIORef v_subset
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_subset
            whileIO (liftA2 (<) (readIORef v_subset) (pure (512 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_subset) (((readIORef v_subset) >>= readArray v_next_cost)) >>= uncurry (writeArray v_optimal)
              liftIO $ (liftA2 (+) (readIORef v_subset) (pure (1 :: Int))) >>= writeIORef v_subset
            liftIO $ (liftA2 (+) (readIORef v_worker) (pure (1 :: Int))) >>= writeIORef v_worker
          v_bit <- liftIO ((pure (1 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_bit) (pure (512 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_subset
            whileIO (liftA2 (<) (readIORef v_subset) (pure (512 :: Int))) $ do
              whenIO (liftA2 (==) (liftA2 rem (liftA2 quot (readIORef v_subset) (readIORef v_bit)) (pure (2 :: Int))) (pure (0 :: Int))) $ do
                v_bigger <- liftIO ((liftA2 (+) (readIORef v_subset) (readIORef v_bit)) >>= newIORef)
                whenIO (liftA2 (<) (((readIORef v_bigger) >>= readArray v_optimal)) (((readIORef v_subset) >>= readArray v_optimal))) $ do
                  liftIO $ liftA2 (,) (readIORef v_subset) (((readIORef v_bigger) >>= readArray v_optimal)) >>= uncurry (writeArray v_optimal)
              liftIO $ (liftA2 (+) (readIORef v_subset) (pure (1 :: Int))) >>= writeIORef v_subset
            liftIO $ (liftA2 (*) (readIORef v_bit) (pure (2 :: Int))) >>= writeIORef v_bit
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_subset
          whileIO (liftA2 (<) (readIORef v_subset) (pure (512 :: Int))) $ do
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_subset) >>= readArray v_optimal)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_subset) (pure (1 :: Int))) >>= writeIORef v_subset
          liftIO $ (liftA2 (+) (readIORef v_project) (pure (1 :: Int))) >>= writeIORef v_project
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
