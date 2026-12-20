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
  v_feature_id <- newArray (0, 743) 0 :: IO (IOUArray Int Int)
  v_thresholds <- newArray (0, 743) 0 :: IO (IOUArray Int Int)
  v_missing_direction <- newArray (0, 743) 0 :: IO (IOUArray Int Int)
  v_leaf_class <- newArray (0, 767) 0 :: IO (IOUArray Int Int)
  v_sensors <- newArray (0, 15) 0 :: IO (IOUArray Int Int)
  v_scores <- newArray (0, 7) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_scenario <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_scenario) (pure (22 :: Int))) $ do
          v_tree <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_tree) (pure (24 :: Int))) $ do
            v_node_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_node_id) (pure (31 :: Int))) $ do
              v_index <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_tree) (pure (31 :: Int))) (readIORef v_node_id)) >>= newIORef)
              liftIO $ liftA2 (,) (readIORef v_index) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_tree) (pure (19 :: Int))) (liftA2 (*) (readIORef v_node_id) (pure (31 :: Int)))) (liftA2 (*) (readIORef v_scenario) (pure (13 :: Int)))) (pure (16 :: Int))) >>= uncurry (writeArray v_feature_id)
              liftIO $ liftA2 (,) (readIORef v_index) (liftA2 (+) (pure (80 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_index) (pure (97 :: Int))) (liftA2 (*) (readIORef v_scenario) (pure (83 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_index) (pure (17 :: Int))) (pure (31 :: Int)))) (pure (364 :: Int)))) >>= uncurry (writeArray v_thresholds)
              liftIO $ liftA2 (,) (readIORef v_index) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_tree) (pure (71 :: Int))) (liftA2 (*) (readIORef v_node_id) (pure (59 :: Int)))) (liftA2 (*) (readIORef v_scenario) (pure (43 :: Int)))) (pure (2 :: Int))) >>= uncurry (writeArray v_missing_direction)
              liftIO $ (liftA2 (+) (readIORef v_node_id) (pure (1 :: Int))) >>= writeIORef v_node_id
            v_leaf <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_leaf) (pure (32 :: Int))) $ do
              v_index <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_tree) (pure (32 :: Int))) (readIORef v_leaf)) >>= newIORef)
              liftIO $ liftA2 (,) (readIORef v_index) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_index) (pure (13 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_index) (pure (19 :: Int))) (pure (17 :: Int)))) (liftA2 (*) (readIORef v_scenario) (pure (19 :: Int)))) (pure (8 :: Int))) >>= uncurry (writeArray v_leaf_class)
              liftIO $ (liftA2 (+) (readIORef v_leaf) (pure (1 :: Int))) >>= writeIORef v_leaf
            liftIO $ (liftA2 (+) (readIORef v_tree) (pure (1 :: Int))) >>= writeIORef v_tree
          v_observation <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_observation) (pure (1024 :: Int))) $ do
            v_field <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_field) (pure (16 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_field) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_observation) (liftA2 (+) (pure (13 :: Int)) (liftA2 (*) (readIORef v_field) (pure (17 :: Int))))) (liftA2 (*) (readIORef v_scenario) (pure (31 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_observation) (pure (23 :: Int))) (pure (19 :: Int)))) (pure (512 :: Int))) >>= uncurry (writeArray v_sensors)
              whenIO (liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_observation) (pure (31 :: Int))) (liftA2 (*) (readIORef v_field) (pure (37 :: Int)))) (liftA2 (*) (readIORef v_scenario) (pure (23 :: Int)))) (pure (43 :: Int))) (pure (8 :: Int))) $ do
                liftIO $ liftA2 (,) (readIORef v_field) (fmap negate (pure (1 :: Int))) >>= uncurry (writeArray v_sensors)
              liftIO $ (liftA2 (+) (readIORef v_field) (pure (1 :: Int))) >>= writeIORef v_field
            v_class_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_class_id) (pure (8 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_class_id) (pure (0 :: Int)) >>= uncurry (writeArray v_scores)
              liftIO $ (liftA2 (+) (readIORef v_class_id) (pure (1 :: Int))) >>= writeIORef v_class_id
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_tree
            whileIO (liftA2 (<) (readIORef v_tree) (pure (24 :: Int))) $ do
              v_node_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whileIO (liftA2 (<) (readIORef v_node_id) (pure (31 :: Int))) $ do
                v_index <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_tree) (pure (31 :: Int))) (readIORef v_node_id)) >>= newIORef)
                liftIO $ (((readIORef v_index) >>= readArray v_feature_id)) >>= writeIORef v_field
                v_value <- liftIO ((((readIORef v_field) >>= readArray v_sensors)) >>= newIORef)
                v_direction <- liftIO ((((readIORef v_index) >>= readArray v_missing_direction)) >>= newIORef)
                whenIO (liftA2 (>=) (readIORef v_value) (pure (0 :: Int))) $ do
                  liftIO $ (pure (0 :: Int)) >>= writeIORef v_direction
                  whenIO (liftA2 (>) (readIORef v_value) (((readIORef v_index) >>= readArray v_thresholds))) $ do
                    liftIO $ (pure (1 :: Int)) >>= writeIORef v_direction
                liftIO $ (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (2 :: Int)) (readIORef v_node_id)) (readIORef v_direction)) (pure (1 :: Int))) >>= writeIORef v_node_id
              liftIO $ (((liftA2 (-) (liftA2 (+) (liftA2 (*) (readIORef v_tree) (pure (32 :: Int))) (readIORef v_node_id)) (pure (31 :: Int))) >>= readArray v_leaf_class)) >>= writeIORef v_class_id
              liftIO $ liftA2 (,) (readIORef v_class_id) (liftA2 (+) (liftA2 (+) (((readIORef v_class_id) >>= readArray v_scores)) (pure (1 :: Int))) (liftA2 rem (readIORef v_tree) (pure (4 :: Int)))) >>= uncurry (writeArray v_scores)
              liftIO $ (liftA2 (+) (readIORef v_tree) (pure (1 :: Int))) >>= writeIORef v_tree
            v_predicted <- liftIO ((pure (0 :: Int)) >>= newIORef)
            liftIO $ (pure (1 :: Int)) >>= writeIORef v_class_id
            whileIO (liftA2 (<) (readIORef v_class_id) (pure (8 :: Int))) $ do
              whenIO (liftA2 (>) (((readIORef v_class_id) >>= readArray v_scores)) (((readIORef v_predicted) >>= readArray v_scores))) $ do
                liftIO $ (readIORef v_class_id) >>= writeIORef v_predicted
              liftIO $ (liftA2 (+) (readIORef v_class_id) (pure (1 :: Int))) >>= writeIORef v_class_id
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (liftA2 (*) (readIORef v_predicted) (pure (128 :: Int))) (((readIORef v_predicted) >>= readArray v_scores))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_observation) (pure (1 :: Int))) >>= writeIORef v_observation
          liftIO $ (liftA2 (+) (readIORef v_scenario) (pure (1 :: Int))) >>= writeIORef v_scenario
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
