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
  v_incident <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  v_incidence_next <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_incidence_item <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_forbidden <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
  v_batch_color <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_scene <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_scene) (pure (32 :: Int))) $ do
          v_node_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_node_id) (pure (1536 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_node_id) (pure (0 :: Int)) >>= uncurry (writeArray v_incident)
            liftIO $ (liftA2 (+) (readIORef v_node_id) (pure (1 :: Int))) >>= writeIORef v_node_id
          v_color <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_color) (pure (128 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_color) (pure (0 :: Int)) >>= uncurry (writeArray v_forbidden)
            liftIO $ (liftA2 (+) (readIORef v_color) (pure (1 :: Int))) >>= writeIORef v_color
          v_edge <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_edge) (pure (1536 :: Int))) $ do
            v_first <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_edge) (pure (71 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_edge) (pure (11 :: Int))) (pure (47 :: Int)))) (liftA2 (*) (readIORef v_scene) (pure (29 :: Int)))) (pure (1536 :: Int))) >>= newIORef)
            v_second <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (readIORef v_first) (pure (1 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_edge) (pure (31 :: Int))) (liftA2 (*) (readIORef v_scene) (pure (17 :: Int)))) (pure (53 :: Int)))) (pure (1536 :: Int))) >>= newIORef)
            v_side_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
            whileIO (liftA2 (<) (readIORef v_side_id) (pure (2 :: Int))) $ do
              liftIO $ (readIORef v_first) >>= writeIORef v_node_id
              whenIO (liftA2 (==) (readIORef v_side_id) (pure (1 :: Int))) $ do
                liftIO $ (readIORef v_second) >>= writeIORef v_node_id
              v_item <- liftIO ((((readIORef v_node_id) >>= readArray v_incident)) >>= newIORef)
              whileIO (liftA2 (>) (readIORef v_item) (pure (0 :: Int))) $ do
                v_prev <- liftIO ((((liftA2 (-) (readIORef v_item) (pure (1 :: Int))) >>= readArray v_incidence_item)) >>= newIORef)
                liftIO $ (((readIORef v_prev) >>= readArray v_batch_color)) >>= writeIORef v_color
                liftIO $ liftA2 (,) (readIORef v_color) (liftA2 (+) (readIORef v_edge) (pure (1 :: Int))) >>= uncurry (writeArray v_forbidden)
                liftIO $ (((liftA2 (-) (readIORef v_item) (pure (1 :: Int))) >>= readArray v_incidence_next)) >>= writeIORef v_item
              liftIO $ (liftA2 (+) (readIORef v_side_id) (pure (1 :: Int))) >>= writeIORef v_side_id
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_color
            whileIO (liftA2 (==) (((readIORef v_color) >>= readArray v_forbidden)) (liftA2 (+) (readIORef v_edge) (pure (1 :: Int)))) $ do
              liftIO $ (liftA2 (+) (readIORef v_color) (pure (1 :: Int))) >>= writeIORef v_color
            liftIO $ liftA2 (,) (readIORef v_edge) (readIORef v_color) >>= uncurry (writeArray v_batch_color)
            v_base <- liftIO ((liftA2 (*) (pure (2 :: Int)) (readIORef v_edge)) >>= newIORef)
            liftIO $ liftA2 (,) (readIORef v_base) (readIORef v_edge) >>= uncurry (writeArray v_incidence_item)
            liftIO $ liftA2 (,) (liftA2 (+) (readIORef v_base) (pure (1 :: Int))) (readIORef v_edge) >>= uncurry (writeArray v_incidence_item)
            liftIO $ liftA2 (,) (readIORef v_base) (((readIORef v_first) >>= readArray v_incident)) >>= uncurry (writeArray v_incidence_next)
            liftIO $ liftA2 (,) (liftA2 (+) (readIORef v_base) (pure (1 :: Int))) (((readIORef v_second) >>= readArray v_incident)) >>= uncurry (writeArray v_incidence_next)
            liftIO $ liftA2 (,) (readIORef v_first) (liftA2 (+) (readIORef v_base) (pure (1 :: Int))) >>= uncurry (writeArray v_incident)
            liftIO $ liftA2 (,) (readIORef v_second) (liftA2 (+) (readIORef v_base) (pure (2 :: Int))) >>= uncurry (writeArray v_incident)
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_color) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_edge) (pure (1 :: Int))) >>= writeIORef v_edge
          liftIO $ (liftA2 (+) (readIORef v_scene) (pure (1 :: Int))) >>= writeIORef v_scene
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
