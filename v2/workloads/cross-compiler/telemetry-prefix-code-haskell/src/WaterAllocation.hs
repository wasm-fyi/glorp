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
  v_weights <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
  v_parent_node <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
  v_left_child <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
  v_right_child <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
  v_active <- newArray (0, 127) 0 :: IO (IOUArray Int Int)
  v_path_bits <- newArray (0, 63) 0 :: IO (IOUArray Int Int)
  v_symbols <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_segment <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_segment) (pure (30 :: Int))) $ do
          v_i <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_i) (pure (128 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_i) (pure (0 :: Int)) >>= uncurry (writeArray v_active)
            liftIO $ liftA2 (,) (readIORef v_i) (pure (0 :: Int)) >>= uncurry (writeArray v_weights)
            liftIO $ liftA2 (,) (readIORef v_i) (pure (0 :: Int)) >>= uncurry (writeArray v_parent_node)
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
          whileIO (liftA2 (<) (readIORef v_i) (pure (1024 :: Int))) $ do
            v_symbol <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_i) (pure (71 :: Int))) (liftA2 (*) (readIORef v_segment) (pure (17 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_i) (pure (19 :: Int))) (pure (13 :: Int)))) (pure (64 :: Int))) >>= newIORef)
            ifIO (liftA2 (<) (liftA2 rem (readIORef v_i) (pure (7 :: Int))) (pure (4 :: Int))) (do
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_i) (pure (3 :: Int))) (liftA2 (*) (readIORef v_segment) (pure (11 :: Int)))) (liftA2 (*) (liftA2 quot (readIORef v_i) (pure (13 :: Int))) (pure (17 :: Int)))) (pure (19 :: Int))) >>= writeIORef v_symbol
              pure ()) (do
              pure ())
            liftIO $ liftA2 (,) (readIORef v_i) (readIORef v_symbol) >>= uncurry (writeArray v_symbols)
            liftIO $ liftA2 (,) (readIORef v_symbol) (liftA2 (+) (((readIORef v_symbol) >>= readArray v_weights)) (pure (1 :: Int))) >>= uncurry (writeArray v_weights)
            liftIO $ liftA2 (,) (readIORef v_symbol) (pure (1 :: Int)) >>= uncurry (writeArray v_active)
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            pure ()
          v_used <- liftIO ((pure (64 :: Int)) >>= newIORef)
          v_creating <- liftIO ((pure (1 :: Int)) >>= newIORef)
          v_root <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (>) (readIORef v_creating) (pure (0 :: Int))) $ do
            v_first <- liftIO ((pure (128 :: Int)) >>= newIORef)
            v_second <- liftIO ((pure (128 :: Int)) >>= newIORef)
            v_first_cost <- liftIO ((pure (2048 :: Int)) >>= newIORef)
            v_second_cost <- liftIO ((pure (2048 :: Int)) >>= newIORef)
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
            whileIO (liftA2 (<) (readIORef v_i) (readIORef v_used)) $ do
              ifIO (liftA2 (==) (((readIORef v_i) >>= readArray v_active)) (pure (1 :: Int))) (do
                v_cost <- liftIO ((((readIORef v_i) >>= readArray v_weights)) >>= newIORef)
                ifIO (liftA2 (<) (readIORef v_cost) (readIORef v_first_cost)) (do
                  liftIO $ (readIORef v_first_cost) >>= writeIORef v_second_cost
                  liftIO $ (readIORef v_first) >>= writeIORef v_second
                  liftIO $ (readIORef v_cost) >>= writeIORef v_first_cost
                  liftIO $ (readIORef v_i) >>= writeIORef v_first
                  pure ()) (do
                  ifIO (liftA2 (<) (readIORef v_cost) (readIORef v_second_cost)) (do
                    liftIO $ (readIORef v_cost) >>= writeIORef v_second_cost
                    liftIO $ (readIORef v_i) >>= writeIORef v_second
                    pure ()) (do
                    pure ())
                  pure ())
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
              pure ()
            ifIO (liftA2 (==) (readIORef v_second) (pure (128 :: Int))) (do
              liftIO $ (pure (0 :: Int)) >>= writeIORef v_creating
              liftIO $ (readIORef v_first) >>= writeIORef v_root
              pure ()) (do
              liftIO $ liftA2 (,) (readIORef v_used) (liftA2 (+) (readIORef v_first_cost) (readIORef v_second_cost)) >>= uncurry (writeArray v_weights)
              liftIO $ liftA2 (,) (readIORef v_first) (readIORef v_used) >>= uncurry (writeArray v_parent_node)
              liftIO $ liftA2 (,) (readIORef v_second) (readIORef v_used) >>= uncurry (writeArray v_parent_node)
              liftIO $ liftA2 (,) (readIORef v_used) (readIORef v_first) >>= uncurry (writeArray v_left_child)
              liftIO $ liftA2 (,) (readIORef v_used) (readIORef v_second) >>= uncurry (writeArray v_right_child)
              liftIO $ liftA2 (,) (readIORef v_first) (pure (0 :: Int)) >>= uncurry (writeArray v_active)
              liftIO $ liftA2 (,) (readIORef v_second) (pure (0 :: Int)) >>= uncurry (writeArray v_active)
              liftIO $ liftA2 (,) (readIORef v_used) (pure (1 :: Int)) >>= uncurry (writeArray v_active)
              liftIO $ (liftA2 (+) (readIORef v_used) (pure (1 :: Int))) >>= writeIORef v_used
              pure ())
            pure ()
          v_bit_count <- liftIO ((pure (0 :: Int)) >>= newIORef)
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
          whileIO (liftA2 (<) (readIORef v_i) (pure (1024 :: Int))) $ do
            v_symbol <- liftIO ((((readIORef v_i) >>= readArray v_symbols)) >>= newIORef)
            v_depth <- liftIO ((pure (0 :: Int)) >>= newIORef)
            v_node_id <- liftIO ((readIORef v_symbol) >>= newIORef)
            whileIO (liftA2 (/=) (readIORef v_node_id) (readIORef v_root)) $ do
              v_parent <- liftIO ((((readIORef v_node_id) >>= readArray v_parent_node)) >>= newIORef)
              v_branch <- liftIO ((pure (0 :: Int)) >>= newIORef)
              ifIO (liftA2 (==) (((readIORef v_parent) >>= readArray v_right_child)) (readIORef v_node_id)) (do
                liftIO $ (pure (1 :: Int)) >>= writeIORef v_branch
                pure ()) (do
                pure ())
              liftIO $ liftA2 (,) (readIORef v_depth) (readIORef v_branch) >>= uncurry (writeArray v_path_bits)
              liftIO $ (liftA2 (+) (readIORef v_depth) (pure (1 :: Int))) >>= writeIORef v_depth
              liftIO $ (readIORef v_parent) >>= writeIORef v_node_id
              pure ()
            liftIO $ (liftA2 (+) (readIORef v_bit_count) (readIORef v_depth)) >>= writeIORef v_bit_count
            liftIO $ (readIORef v_root) >>= writeIORef v_node_id
            whileIO (liftA2 (>) (readIORef v_depth) (pure (0 :: Int))) $ do
              liftIO $ (liftA2 (-) (readIORef v_depth) (pure (1 :: Int))) >>= writeIORef v_depth
              ifIO (liftA2 (==) (((readIORef v_depth) >>= readArray v_path_bits)) (pure (0 :: Int))) (do
                liftIO $ (((readIORef v_node_id) >>= readArray v_left_child)) >>= writeIORef v_node_id
                pure ()) (do
                liftIO $ (((readIORef v_node_id) >>= readArray v_right_child)) >>= writeIORef v_node_id
                pure ())
              pure ()
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_node_id) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            pure ()
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_bit_count) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          liftIO $ (liftA2 (+) (readIORef v_segment) (pure (1 :: Int))) >>= writeIORef v_segment
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
