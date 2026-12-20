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
  v_optimal <- newArray (0, 768) 0 :: IO (IOUArray Int Int)
  v_pending_cost <- newArray (0, 768) 0 :: IO (IOUArray Int Int)
  v_picks <- newArray (0, 3844) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_center <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_center) (pure (28 :: Int))) $ do
          v_demand <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<=) (readIORef v_demand) (pure (768 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_demand) (pure (999999 :: Int)) >>= uncurry (writeArray v_optimal)
            liftIO $ (liftA2 (+) (readIORef v_demand) (pure (1 :: Int))) >>= writeIORef v_demand
          liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray v_optimal)
          v_pack_kind <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_pack_kind) (pure (5 :: Int))) $ do
            v_units <- liftIO ((liftA2 (+) (pure (11 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_pack_kind) (pure (23 :: Int))) (liftA2 (*) (readIORef v_center) (pure (7 :: Int)))) (pure (43 :: Int)))) >>= newIORef)
            v_postage <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_units) (liftA2 (+) (pure (4 :: Int)) (readIORef v_pack_kind))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_center) (pure (31 :: Int))) (liftA2 (*) (readIORef v_pack_kind) (pure (19 :: Int)))) (pure (53 :: Int)))) >>= newIORef)
            v_stock <- liftIO ((liftA2 (+) (pure (6 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_center) (pure (17 :: Int))) (liftA2 (*) (readIORef v_pack_kind) (pure (23 :: Int)))) (pure (12 :: Int)))) >>= newIORef)
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_demand
            whileIO (liftA2 (<=) (readIORef v_demand) (pure (768 :: Int))) $ do
              v_count <- liftIO ((pure (0 :: Int)) >>= newIORef)
              v_balance <- liftIO ((readIORef v_demand) >>= newIORef)
              v_best <- liftIO ((pure (999999 :: Int)) >>= newIORef)
              v_best_count <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whileIO (((liftA2 (>=) (readIORef v_balance) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (<=) (readIORef v_count) (readIORef v_stock)) else pure False)) $ do
                v_proposed <- liftIO ((liftA2 (+) (((readIORef v_balance) >>= readArray v_optimal)) (liftA2 (*) (readIORef v_count) (readIORef v_postage))) >>= newIORef)
                whenIO (liftA2 (<) (readIORef v_proposed) (readIORef v_best)) $ do
                  liftIO $ (readIORef v_proposed) >>= writeIORef v_best
                  liftIO $ (readIORef v_count) >>= writeIORef v_best_count
                liftIO $ (liftA2 (-) (readIORef v_balance) (readIORef v_units)) >>= writeIORef v_balance
                liftIO $ (liftA2 (+) (readIORef v_count) (pure (1 :: Int))) >>= writeIORef v_count
              liftIO $ liftA2 (,) (readIORef v_demand) (readIORef v_best) >>= uncurry (writeArray v_pending_cost)
              liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readIORef v_pack_kind) (pure (769 :: Int))) (readIORef v_demand)) (readIORef v_best_count) >>= uncurry (writeArray v_picks)
              liftIO $ (liftA2 (+) (readIORef v_demand) (pure (1 :: Int))) >>= writeIORef v_demand
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_demand
            whileIO (liftA2 (<=) (readIORef v_demand) (pure (768 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_demand) (((readIORef v_demand) >>= readArray v_pending_cost)) >>= uncurry (writeArray v_optimal)
              liftIO $ (liftA2 (+) (readIORef v_demand) (pure (1 :: Int))) >>= writeIORef v_demand
            liftIO $ (liftA2 (+) (readIORef v_pack_kind) (pure (1 :: Int))) >>= writeIORef v_pack_kind
          v_index <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_index) (pure (80 :: Int))) $ do
            liftIO $ (liftA2 (+) (pure (60 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_index) (pure (17 :: Int))) (liftA2 (*) (readIORef v_center) (pure (13 :: Int)))) (pure (654 :: Int)))) >>= writeIORef v_demand
            v_candidate <- liftIO ((readIORef v_demand) >>= newIORef)
            v_chosen <- liftIO ((readIORef v_demand) >>= newIORef)
            v_min_cost <- liftIO ((pure (999999 :: Int)) >>= newIORef)
            whileIO (liftA2 (<=) (readIORef v_candidate) (liftA2 (+) (readIORef v_demand) (pure (24 :: Int)))) $ do
              v_fee <- liftIO ((liftA2 (+) (((readIORef v_candidate) >>= readArray v_optimal)) (liftA2 (*) (pure (13 :: Int)) (liftA2 (-) (readIORef v_candidate) (readIORef v_demand)))) >>= newIORef)
              whenIO (liftA2 (<) (readIORef v_fee) (readIORef v_min_cost)) $ do
                liftIO $ (readIORef v_fee) >>= writeIORef v_min_cost
                liftIO $ (readIORef v_candidate) >>= writeIORef v_chosen
              liftIO $ (liftA2 (+) (readIORef v_candidate) (pure (1 :: Int))) >>= writeIORef v_candidate
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_min_cost) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_chosen) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            whenIO (liftA2 (<) (readIORef v_min_cost) (pure (999999 :: Int))) $ do
              liftIO $ (pure (5 :: Int)) >>= writeIORef v_pack_kind
              whileIO (liftA2 (>) (readIORef v_pack_kind) (pure (0 :: Int))) $ do
                liftIO $ (liftA2 (-) (readIORef v_pack_kind) (pure (1 :: Int))) >>= writeIORef v_pack_kind
                v_count <- liftIO ((((liftA2 (+) (liftA2 (*) (readIORef v_pack_kind) (pure (769 :: Int))) (readIORef v_chosen)) >>= readArray v_picks)) >>= newIORef)
                liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_count) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
                v_units <- liftIO ((liftA2 (+) (pure (11 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_pack_kind) (pure (23 :: Int))) (liftA2 (*) (readIORef v_center) (pure (7 :: Int)))) (pure (43 :: Int)))) >>= newIORef)
                liftIO $ (liftA2 (-) (readIORef v_chosen) (liftA2 (*) (readIORef v_count) (readIORef v_units))) >>= writeIORef v_chosen
            liftIO $ (liftA2 (+) (readIORef v_index) (pure (1 :: Int))) >>= writeIORef v_index
          liftIO $ (liftA2 (+) (readIORef v_center) (pure (1 :: Int))) >>= writeIORef v_center
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
