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
  v_head_weight <- newArray (0, 256) 0 :: IO (IOUArray Int Int)
  v_next_edge <- newArray (0, 3072) 0 :: IO (IOUArray Int Int)
  v_from_node <- newArray (0, 3072) 0 :: IO (IOUArray Int Int)
  v_to_node <- newArray (0, 3072) 0 :: IO (IOUArray Int Int)
  v_leader <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  v_size_group <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_district <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_district) (pure (24 :: Int))) $ do
          v_weight <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_weight) (pure (257 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_weight) (pure (0 :: Int)) >>= uncurry (writeArray v_head_weight)
            liftIO $ (liftA2 (+) (readIORef v_weight) (pure (1 :: Int))) >>= writeIORef v_weight
          v_node_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_node_id) (pure (512 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_node_id) (readIORef v_node_id) >>= uncurry (writeArray v_leader)
            liftIO $ liftA2 (,) (readIORef v_node_id) (pure (1 :: Int)) >>= uncurry (writeArray v_size_group)
            liftIO $ (liftA2 (+) (readIORef v_node_id) (pure (1 :: Int))) >>= writeIORef v_node_id
          v_edge <- liftIO ((pure (1 :: Int)) >>= newIORef)
          whileIO (liftA2 (<=) (readIORef v_edge) (pure (3072 :: Int))) $ do
            v_from_id <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_edge) (pure (31 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_edge) (pure (19 :: Int))) (pure (71 :: Int)))) (liftA2 (*) (readIORef v_district) (pure (43 :: Int)))) (pure (512 :: Int))) >>= newIORef)
            v_to_id <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (readIORef v_from_id) (pure (1 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_edge) (pure (173 :: Int))) (liftA2 (*) (readIORef v_district) (pure (13 :: Int)))) (pure (511 :: Int)))) (pure (512 :: Int))) >>= newIORef)
            liftIO $ (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_edge) (pure (97 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_edge) (pure (37 :: Int))) (pure (29 :: Int)))) (liftA2 (*) (readIORef v_district) (pure (137 :: Int)))) (pure (256 :: Int)))) >>= writeIORef v_weight
            whenIO (liftA2 (<=) (readIORef v_edge) (pure (512 :: Int))) $ do
              liftIO $ (liftA2 (-) (readIORef v_edge) (pure (1 :: Int))) >>= writeIORef v_from_id
              liftIO $ (liftA2 rem (readIORef v_edge) (pure (512 :: Int))) >>= writeIORef v_to_id
            liftIO $ liftA2 (,) (readIORef v_edge) (readIORef v_from_id) >>= uncurry (writeArray v_from_node)
            liftIO $ liftA2 (,) (readIORef v_edge) (readIORef v_to_id) >>= uncurry (writeArray v_to_node)
            liftIO $ liftA2 (,) (readIORef v_edge) (((readIORef v_weight) >>= readArray v_head_weight)) >>= uncurry (writeArray v_next_edge)
            liftIO $ liftA2 (,) (readIORef v_weight) (readIORef v_edge) >>= uncurry (writeArray v_head_weight)
            liftIO $ (liftA2 (+) (readIORef v_edge) (pure (1 :: Int))) >>= writeIORef v_edge
          v_connected <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_total <- liftIO ((pure (0 :: Int)) >>= newIORef)
          liftIO $ (pure (1 :: Int)) >>= writeIORef v_weight
          whileIO (((liftA2 (<) (readIORef v_weight) (pure (257 :: Int))) >>= \pass -> if pass then (liftA2 (<) (readIORef v_connected) (pure (511 :: Int))) else pure False)) $ do
            liftIO $ (((readIORef v_weight) >>= readArray v_head_weight)) >>= writeIORef v_edge
            whileIO (((liftA2 (>) (readIORef v_edge) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (<) (readIORef v_connected) (pure (511 :: Int))) else pure False)) $ do
              v_a <- liftIO ((((readIORef v_edge) >>= readArray v_from_node)) >>= newIORef)
              v_b <- liftIO ((((readIORef v_edge) >>= readArray v_to_node)) >>= newIORef)
              whileIO (liftA2 (/=) (((readIORef v_a) >>= readArray v_leader)) (readIORef v_a)) $ do
                v_prior <- liftIO ((((readIORef v_a) >>= readArray v_leader)) >>= newIORef)
                liftIO $ liftA2 (,) (readIORef v_a) (((readIORef v_prior) >>= readArray v_leader)) >>= uncurry (writeArray v_leader)
                liftIO $ (((readIORef v_a) >>= readArray v_leader)) >>= writeIORef v_a
              whileIO (liftA2 (/=) (((readIORef v_b) >>= readArray v_leader)) (readIORef v_b)) $ do
                v_prior <- liftIO ((((readIORef v_b) >>= readArray v_leader)) >>= newIORef)
                liftIO $ liftA2 (,) (readIORef v_b) (((readIORef v_prior) >>= readArray v_leader)) >>= uncurry (writeArray v_leader)
                liftIO $ (((readIORef v_b) >>= readArray v_leader)) >>= writeIORef v_b
              whenIO (liftA2 (/=) (readIORef v_a) (readIORef v_b)) $ do
                whenIO (liftA2 (<) (((readIORef v_a) >>= readArray v_size_group)) (((readIORef v_b) >>= readArray v_size_group))) $ do
                  v_swap <- liftIO ((readIORef v_a) >>= newIORef)
                  liftIO $ (readIORef v_b) >>= writeIORef v_a
                  liftIO $ (readIORef v_swap) >>= writeIORef v_b
                liftIO $ liftA2 (,) (readIORef v_b) (readIORef v_a) >>= uncurry (writeArray v_leader)
                liftIO $ liftA2 (,) (readIORef v_a) (liftA2 (+) (((readIORef v_a) >>= readArray v_size_group)) (((readIORef v_b) >>= readArray v_size_group))) >>= uncurry (writeArray v_size_group)
                liftIO $ (liftA2 (+) (readIORef v_connected) (pure (1 :: Int))) >>= writeIORef v_connected
                liftIO $ (liftA2 (+) (readIORef v_total) (readIORef v_weight)) >>= writeIORef v_total
              liftIO $ (((readIORef v_edge) >>= readArray v_next_edge)) >>= writeIORef v_edge
            liftIO $ (liftA2 (+) (readIORef v_weight) (pure (1 :: Int))) >>= writeIORef v_weight
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_total) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_connected) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (liftA2 (+) (readIORef v_district) (pure (1 :: Int))) >>= writeIORef v_district
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
