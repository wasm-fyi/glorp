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
  v_children <- newArray (0, 131071) 0 :: IO (IOUArray Int Int)
  v_counts <- newArray (0, 8191) 0 :: IO (IOUArray Int Int)
  v_letters <- newArray (0, 14) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_depot <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_depot) (pure (12 :: Int))) $ do
          v_pos <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_pos) (pure (131072 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_pos) (pure (0 :: Int)) >>= uncurry (writeArray v_children)
            liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
          v_item <- liftIO ((pure (0 :: Int)) >>= newIORef)
          v_next_node <- liftIO ((pure (1 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_item) (pure (512 :: Int))) $ do
            v_length <- liftIO ((liftA2 (+) (pure (5 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_item) (pure (17 :: Int))) (readIORef v_depot)) (pure (8 :: Int)))) >>= newIORef)
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_pos
            whileIO (liftA2 (<) (readIORef v_pos) (readIORef v_length)) $ do
              v_symbol <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 (*) (liftA2 quot (readIORef v_item) (pure (11 :: Int))) (liftA2 (+) (readIORef v_pos) (pure (7 :: Int)))) (pure (13 :: Int))) (liftA2 (*) (readIORef v_item) (liftA2 (+) (pure (19 :: Int)) (readIORef v_pos)))) (liftA2 (*) (readIORef v_depot) (pure (5 :: Int)))) (pure (16 :: Int))) >>= newIORef)
              whenIO (liftA2 (<) (readIORef v_pos) (pure (3 :: Int))) $ do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (liftA2 quot (readIORef v_item) (pure (19 :: Int))) (liftA2 (+) (readIORef v_pos) (pure (7 :: Int)))) (liftA2 (*) (readIORef v_depot) (pure (3 :: Int)))) (pure (16 :: Int))) >>= writeIORef v_symbol
              liftIO $ liftA2 (,) (readIORef v_pos) (readIORef v_symbol) >>= uncurry (writeArray v_letters)
              liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
            v_node_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_pos
            whileIO (liftA2 (<) (readIORef v_pos) (readIORef v_length)) $ do
              v_edge <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_node_id) (pure (16 :: Int))) (((readIORef v_pos) >>= readArray v_letters))) >>= newIORef)
              v_child <- liftIO ((((readIORef v_edge) >>= readArray v_children)) >>= newIORef)
              whenIO (liftA2 (==) (readIORef v_child) (pure (0 :: Int))) $ do
                liftIO $ (readIORef v_next_node) >>= writeIORef v_child
                liftIO $ (liftA2 (+) (readIORef v_next_node) (pure (1 :: Int))) >>= writeIORef v_next_node
                liftIO $ liftA2 (,) (readIORef v_edge) (readIORef v_child) >>= uncurry (writeArray v_children)
                liftIO $ liftA2 (,) (readIORef v_child) (pure (0 :: Int)) >>= uncurry (writeArray v_counts)
              liftIO $ liftA2 (,) (readIORef v_child) (liftA2 (+) (((readIORef v_child) >>= readArray v_counts)) (pure (1 :: Int))) >>= uncurry (writeArray v_counts)
              liftIO $ (readIORef v_child) >>= writeIORef v_node_id
              liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_node_id
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_pos
            whileIO (liftA2 (<) (readIORef v_pos) (liftA2 (-) (readIORef v_length) (pure (2 :: Int)))) $ do
              liftIO $ (((liftA2 (+) (liftA2 (*) (readIORef v_node_id) (pure (16 :: Int))) (((readIORef v_pos) >>= readArray v_letters))) >>= readArray v_children)) >>= writeIORef v_node_id
              liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_node_id) >>= readArray v_counts)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
              liftIO $ (liftA2 (+) (readIORef v_pos) (pure (1 :: Int))) >>= writeIORef v_pos
            liftIO $ (liftA2 (+) (readIORef v_item) (pure (1 :: Int))) >>= writeIORef v_item
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_next_node) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (liftA2 (+) (readIORef v_depot) (pure (1 :: Int))) >>= writeIORef v_depot
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
