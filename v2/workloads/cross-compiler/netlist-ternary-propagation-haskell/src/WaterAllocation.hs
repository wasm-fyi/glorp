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
  v_node_a <- newArray (0, 767) 0 :: IO (IOUArray Int Int)
  v_node_b <- newArray (0, 767) 0 :: IO (IOUArray Int Int)
  v_gate_kind <- newArray (0, 767) 0 :: IO (IOUArray Int Int)
  v_levels <- newArray (0, 767) 0 :: IO (IOUArray Int Int)
  v_previous <- newArray (0, 767) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_board <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_board) (pure (24 :: Int))) $ do
          v_node_id <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_node_id) (pure (768 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_node_id) (pure (2 :: Int)) >>= uncurry (writeArray v_previous)
            ifIO (liftA2 (>=) (readIORef v_node_id) (pure (32 :: Int))) (do
              liftIO $ liftA2 (,) (readIORef v_node_id) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_node_id) (pure (17 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_node_id) (pure (31 :: Int))) (pure (73 :: Int)))) (liftA2 (*) (readIORef v_board) (pure (19 :: Int)))) (readIORef v_node_id)) >>= uncurry (writeArray v_node_a)
              liftIO $ liftA2 (,) (readIORef v_node_id) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_node_id) (pure (71 :: Int))) (liftA2 (*) (liftA2 quot (readIORef v_node_id) (pure (17 :: Int))) (pure (31 :: Int)))) (liftA2 (*) (readIORef v_board) (pure (43 :: Int)))) (readIORef v_node_id)) >>= uncurry (writeArray v_node_b)
              liftIO $ liftA2 (,) (readIORef v_node_id) (liftA2 rem (liftA2 (+) (liftA2 (*) (readIORef v_node_id) (pure (17 :: Int))) (liftA2 (*) (readIORef v_board) (pure (13 :: Int)))) (pure (5 :: Int))) >>= uncurry (writeArray v_gate_kind)
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readIORef v_node_id) (pure (1 :: Int))) >>= writeIORef v_node_id
            pure ()
          v_pattern <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_pattern) (pure (96 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeIORef v_node_id
            whileIO (liftA2 (<) (readIORef v_node_id) (pure (32 :: Int))) $ do
              v_seed <- liftIO ((liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_node_id) (pure (13 :: Int))) (liftA2 (*) (readIORef v_pattern) (liftA2 (+) (pure (31 :: Int)) (liftA2 rem (readIORef v_node_id) (pure (7 :: Int)))))) (liftA2 (*) (readIORef v_board) (pure (19 :: Int)))) (pure (43 :: Int))) >>= newIORef)
              liftIO $ liftA2 (,) (readIORef v_node_id) (liftA2 rem (readIORef v_seed) (pure (2 :: Int))) >>= uncurry (writeArray v_levels)
              ifIO (liftA2 (<) (readIORef v_seed) (pure (7 :: Int))) (do
                liftIO $ liftA2 (,) (readIORef v_node_id) (pure (2 :: Int)) >>= uncurry (writeArray v_levels)
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readIORef v_node_id) (pure (1 :: Int))) >>= writeIORef v_node_id
              pure ()
            whileIO (liftA2 (<) (readIORef v_node_id) (pure (768 :: Int))) $ do
              v_i <- liftIO ((((readIORef v_node_id) >>= readArray v_node_a)) >>= newIORef)
              v_j <- liftIO ((((readIORef v_node_id) >>= readArray v_node_b)) >>= newIORef)
              v_a <- liftIO ((((readIORef v_i) >>= readArray v_levels)) >>= newIORef)
              v_b <- liftIO ((((readIORef v_j) >>= readArray v_levels)) >>= newIORef)
              v_op <- liftIO ((((readIORef v_node_id) >>= readArray v_gate_kind)) >>= newIORef)
              v_value <- liftIO ((pure (2 :: Int)) >>= newIORef)
              ifIO (liftA2 (==) (readIORef v_op) (pure (0 :: Int))) (do
                ifIO (((liftA2 (==) (readIORef v_a) (pure (0 :: Int))) >>= \pass -> if pass then pure True else (liftA2 (==) (readIORef v_b) (pure (0 :: Int))))) (do
                  liftIO $ (pure (0 :: Int)) >>= writeIORef v_value
                  pure ()) (do
                  ifIO (((liftA2 (==) (readIORef v_a) (pure (1 :: Int))) >>= \pass -> if pass then (liftA2 (==) (readIORef v_b) (pure (1 :: Int))) else pure False)) (do
                    liftIO $ (pure (1 :: Int)) >>= writeIORef v_value
                    pure ()) (do
                    pure ())
                  pure ())
                pure ()) (do
                ifIO (liftA2 (==) (readIORef v_op) (pure (1 :: Int))) (do
                  ifIO (((liftA2 (==) (readIORef v_a) (pure (1 :: Int))) >>= \pass -> if pass then pure True else (liftA2 (==) (readIORef v_b) (pure (1 :: Int))))) (do
                    liftIO $ (pure (1 :: Int)) >>= writeIORef v_value
                    pure ()) (do
                    ifIO (((liftA2 (==) (readIORef v_a) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (==) (readIORef v_b) (pure (0 :: Int))) else pure False)) (do
                      liftIO $ (pure (0 :: Int)) >>= writeIORef v_value
                      pure ()) (do
                      pure ())
                    pure ())
                  pure ()) (do
                  ifIO (liftA2 (==) (readIORef v_op) (pure (2 :: Int))) (do
                    ifIO (((liftA2 (<) (readIORef v_a) (pure (2 :: Int))) >>= \pass -> if pass then (liftA2 (<) (readIORef v_b) (pure (2 :: Int))) else pure False)) (do
                      liftIO $ (liftA2 rem (liftA2 (+) (readIORef v_a) (readIORef v_b)) (pure (2 :: Int))) >>= writeIORef v_value
                      pure ()) (do
                      pure ())
                    pure ()) (do
                    ifIO (liftA2 (==) (readIORef v_op) (pure (3 :: Int))) (do
                      ifIO (liftA2 (<) (readIORef v_a) (pure (2 :: Int))) (do
                        liftIO $ (liftA2 (-) (pure (1 :: Int)) (readIORef v_a)) >>= writeIORef v_value
                        pure ()) (do
                        pure ())
                      pure ()) (do
                      ifIO (liftA2 (==) (readIORef v_a) (readIORef v_b)) (do
                        liftIO $ (readIORef v_a) >>= writeIORef v_value
                        pure ()) (do
                        pure ())
                      pure ())
                    pure ())
                  pure ())
                pure ())
              liftIO $ liftA2 (,) (readIORef v_node_id) (readIORef v_value) >>= uncurry (writeArray v_levels)
              ifIO (((liftA2 (>=) (readIORef v_node_id) (pure (704 :: Int))) >>= \pass -> if pass then (liftA2 (/=) (readIORef v_value) (((readIORef v_node_id) >>= readArray v_previous))) else pure False)) (do
                liftIO $ (((readIORef v_digest) >>= \arg_0 -> (liftA2 (+) (liftA2 (*) (readIORef v_node_id) (pure (3 :: Int))) (readIORef v_value)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
                pure ()) (do
                pure ())
              liftIO $ liftA2 (,) (readIORef v_node_id) (readIORef v_value) >>= uncurry (writeArray v_previous)
              liftIO $ (liftA2 (+) (readIORef v_node_id) (pure (1 :: Int))) >>= writeIORef v_node_id
              pure ()
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_pattern) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_pattern) (pure (1 :: Int))) >>= writeIORef v_pattern
            pure ()
          liftIO $ (liftA2 (+) (readIORef v_board) (pure (1 :: Int))) >>= writeIORef v_board
          pure ()
        liftIO (readIORef v_digest) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
