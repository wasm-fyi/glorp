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
  v_cooccurrence <- newArray (0, 16383) 0 :: IO (IOUArray Int Int)
  v_basket <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  v_priority <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_period <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_period) (pure (22 :: Int))) $ do
          v_pos <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_pos) (pure (16384 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_pos) (pure (0 :: Int)) >>= uncurry (writeArray v_cooccurrence)
            liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
          v_transaction <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_transaction) (pure (640 :: Int))) $ do
            v_count <- liftIO ((liftA2 (+) (pure (4 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_transaction) (pure (19 :: Int))) (liftA2 (*) (readIORef v_period) (pure (31 :: Int)))) (pure (9 :: Int)))) >>= newIORef)
            v_item <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_item) (readIORef v_count)) $ do
              v_family <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_transaction) (pure (71 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_transaction) (pure (17 :: Int))) (pure (13 :: Int)))) (liftA2 (*) (readIORef v_period) (pure (41 :: Int)))) (pure (16 :: Int))) >>= newIORef)
              liftIO $ liftA2 (,) (readIORef v_item) (liftA2 (+) (liftA2 (*) (readIORef v_family) (pure (8 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_transaction) (liftA2 (+) (pure (7 :: Int)) (readIORef v_item))) (liftA2 (*) (liftA2 quot (readIORef v_item) (pure (3 :: Int))) (pure (13 :: Int)))) (liftA2 (*) (readIORef v_period) (pure (19 :: Int)))) (pure (8 :: Int)))) >>= uncurry (writeArray v_basket)
              whenIO (liftA2 (==) (liftA2 rem (readIORef v_item) (pure (4 :: Int))) (pure (0 :: Int))) $ do
                liftIO $ liftA2 (,) (readIORef v_item) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_transaction) (pure (97 :: Int))) (liftA2 (*) (readIORef v_item) (pure (71 :: Int)))) (liftA2 (*) (readIORef v_period) (pure (19 :: Int)))) (pure (128 :: Int))) >>= uncurry (writeArray v_basket)
              liftIO $ (liftA2 (+) (readIORef v_item) (pure (1 :: Int))) >>= writeIORef v_item
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_item
            whileIO (liftA2 (<) (readIORef v_item) (readIORef v_count)) $ do
              v_first <- liftIO ((((readIORef v_item) >>= readArray v_basket)) >>= newIORef)
              v_next <- liftIO ((liftA2 (+) (readIORef v_item) (pure (1 :: Int))) >>= newIORef)
              whileIO (liftA2 (<) (readIORef v_next) (readIORef v_count)) $ do
                v_second <- liftIO ((((readIORef v_next) >>= readArray v_basket)) >>= newIORef)
                whenIO (liftA2 (/=) (readIORef v_first) (readIORef v_second)) $ do
                  liftIO $ (liftA2 (+) (liftA2 (*) (readIORef v_first) (pure (128 :: Int))) (readIORef v_second)) >>= writeIORef v_pos
                  liftIO $ liftA2 (,) (readIORef v_pos) (liftA2 (+) (((readIORef v_pos) >>= readArray v_cooccurrence)) (pure (1 :: Int))) >>= uncurry (writeArray v_cooccurrence)
                  liftIO $ (liftA2 (+) (liftA2 (*) (readIORef v_second) (pure (128 :: Int))) (readIORef v_first)) >>= writeIORef v_pos
                  liftIO $ liftA2 (,) (readIORef v_pos) (liftA2 (+) (((readIORef v_pos) >>= readArray v_cooccurrence)) (pure (1 :: Int))) >>= uncurry (writeArray v_cooccurrence)
                liftIO $ (liftA2 (+) (readIORef v_next) (pure (1 :: Int))) >>= writeIORef v_next
              liftIO $ (liftA2 (+) (readIORef v_item) (pure (1 :: Int))) >>= writeIORef v_item
            liftIO $ (liftA2 (+) (readIORef v_transaction) (pure (1 :: Int))) >>= writeIORef v_transaction
          v_sku <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_sku) (pure (128 :: Int))) $ do
            v_other <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_other) (pure (128 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_other) (((liftA2 (+) (liftA2 (*) (readIORef v_sku) (pure (128 :: Int))) (readIORef v_other)) >>= readArray v_cooccurrence)) >>= uncurry (writeArray v_priority)
              liftIO $ (liftA2 (+) (readIORef v_other) (pure (1 :: Int))) >>= writeIORef v_other
            v_index <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_index) (pure (6 :: Int))) $ do
              v_selected <- liftIO ((pure (0 :: Int)) >>= newIORef)
              liftIO $ (pure (1 :: Int)) >>= writeIORef v_other
              whileIO (liftA2 (<) (readIORef v_other) (pure (128 :: Int))) $ do
                whenIO (liftA2 (>) (((readIORef v_other) >>= readArray v_priority)) (((readIORef v_selected) >>= readArray v_priority))) $ do
                  liftIO $ (readIORef v_other) >>= writeIORef v_selected
                liftIO $ (liftA2 (+) (readIORef v_other) (pure (1 :: Int))) >>= writeIORef v_other
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_selected) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_selected) >>= readArray v_priority)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ liftA2 (,) (readIORef v_selected) (fmap negate (pure (1 :: Int))) >>= uncurry (writeArray v_priority)
              liftIO $ (liftA2 (+) (readIORef v_index) (pure (1 :: Int))) >>= writeIORef v_index
            liftIO $ (liftA2 (+) (readIORef v_sku) (pure (1 :: Int))) >>= writeIORef v_sku
          liftIO $ (liftA2 (+) (readIORef v_period) (pure (1 :: Int))) >>= writeIORef v_period
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
