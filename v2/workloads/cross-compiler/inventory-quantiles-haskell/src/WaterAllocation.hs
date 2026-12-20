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
  v_bin_counts <- newArray (0, 1024) 0 :: IO (IOUArray Int Int)
  v_inventory <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_region <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_region) (pure (14 :: Int))) $ do
          v_pos <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_pos) (pure (1025 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_pos) (pure (0 :: Int)) >>= uncurry (writeArray v_bin_counts)
            liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
          v_item <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_item) (pure (3072 :: Int))) $ do
            v_price <- liftIO ((liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_item) (pure (23 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_item) (pure (11 :: Int))) (pure (69 :: Int)))) (liftA2 (*) (readIORef v_region) (pure (7 :: Int)))) (pure (1024 :: Int)))) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_item) (readIORef v_price) >>= uncurry (writeArray v_inventory)
            liftIO $ (readIORef v_price) >>= writeIORef v_pos
            whileIO (liftA2 (<=) (readIORef v_pos) (pure (1024 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_pos) (liftA2 (+) (((readIORef v_pos) >>= readArray v_bin_counts)) (pure (1 :: Int))) >>= uncurry (writeArray v_bin_counts)
              v_step <- liftIO ((pure (1 :: Int)) >>= newIORef)
              whileIO (liftA2 (==) (liftA2 rem (liftA2 quot (readIORef v_pos) (readIORef v_step)) (pure (2 :: Int))) (pure (0 :: Int))) $ do
                liftIO $ (liftA2 (*) (readIORef v_step) (pure (2 :: Int))) >>= writeIORef v_step
              liftIO $ (liftA2 (+) (readIORef v_pos) (readIORef v_step)) >>= writeIORef v_pos
            liftIO $ (liftA2 (+) (readIORef v_item) (pure (1 :: Int))) >>= writeIORef v_item
          v_order <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_order) (pure (3072 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_order) (pure (19 :: Int))) (liftA2 (*) (readIORef v_region) (pure (7 :: Int)))) (pure (3072 :: Int))) >>= writeIORef v_item
            v_old_price <- liftIO ((((readIORef v_item) >>= readArray v_inventory)) >>= newIORef)
            v_new_price <- liftIO ((liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_old_price) (pure (5 :: Int))) (liftA2 (*) (liftA2 rem (readIORef v_order) (pure (17 :: Int))) (pure (39 :: Int)))) (readIORef v_region)) (pure (1024 :: Int)))) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_item) (readIORef v_new_price) >>= uncurry (writeArray v_inventory)
            liftIO $ (readIORef v_old_price) >>= writeIORef v_pos
            whileIO (liftA2 (<=) (readIORef v_pos) (pure (1024 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_pos) (liftA2 (-) (((readIORef v_pos) >>= readArray v_bin_counts)) (pure (1 :: Int))) >>= uncurry (writeArray v_bin_counts)
              v_step <- liftIO ((pure (1 :: Int)) >>= newIORef)
              whileIO (liftA2 (==) (liftA2 rem (liftA2 quot (readIORef v_pos) (readIORef v_step)) (pure (2 :: Int))) (pure (0 :: Int))) $ do
                liftIO $ (liftA2 (*) (readIORef v_step) (pure (2 :: Int))) >>= writeIORef v_step
              liftIO $ (liftA2 (+) (readIORef v_pos) (readIORef v_step)) >>= writeIORef v_pos
            liftIO $ (readIORef v_new_price) >>= writeIORef v_pos
            whileIO (liftA2 (<=) (readIORef v_pos) (pure (1024 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_pos) (liftA2 (+) (((readIORef v_pos) >>= readArray v_bin_counts)) (pure (1 :: Int))) >>= uncurry (writeArray v_bin_counts)
              v_step <- liftIO ((pure (1 :: Int)) >>= newIORef)
              whileIO (liftA2 (==) (liftA2 rem (liftA2 quot (readIORef v_pos) (readIORef v_step)) (pure (2 :: Int))) (pure (0 :: Int))) $ do
                liftIO $ (liftA2 (*) (readIORef v_step) (pure (2 :: Int))) >>= writeIORef v_step
              liftIO $ (liftA2 (+) (readIORef v_pos) (readIORef v_step)) >>= writeIORef v_pos
            whenIO (liftA2 (==) (liftA2 rem (readIORef v_order) (pure (13 :: Int))) (pure (0 :: Int))) $ do
              v_target <- liftIO ((liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_order) (pure (179 :: Int))) (liftA2 (*) (readIORef v_region) (pure (7 :: Int)))) (pure (3072 :: Int)))) >>= newIORef)
              v_jump <- liftIO ((pure (1024 :: Int)) >>= newIORef)
              liftIO $ (pure (0 :: Int)) >>= writeIORef v_pos
              whileIO (liftA2 (>) (readIORef v_jump) (pure (0 :: Int))) $ do
                v_candidate <- liftIO ((liftA2 (+) (readIORef v_pos) (readIORef v_jump)) >>= newIORef)
                whenIO (liftA2 (<=) (readIORef v_candidate) (pure (1024 :: Int))) $ do
                  whenIO (liftA2 (<) (((readIORef v_candidate) >>= readArray v_bin_counts)) (readIORef v_target)) $ do
                    liftIO $ (liftA2 (-) (readIORef v_target) (((readIORef v_candidate) >>= readArray v_bin_counts))) >>= writeIORef v_target
                    liftIO $ (readIORef v_candidate) >>= writeIORef v_pos
                liftIO $ (liftA2 quot (readIORef v_jump) (pure (2 :: Int))) >>= writeIORef v_jump
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_order) (pure (1 :: Int))) >>= writeIORef v_order
          liftIO $ (liftA2 (+) (readIORef v_region) (pure (1 :: Int))) >>= writeIORef v_region
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
