{-# LANGUAGE ForeignFunctionInterface #-}

module WaterAllocation where

import Control.Applicative (liftA2)
import Control.Monad (void, when)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Except (runExceptT, throwE)
import Data.Array.IO (IOUArray, newArray, readArray, writeArray)
import System.Mem (performGC)
import Data.Word (Word32)

foreign export ccall benchmark :: IO Word32
benchmark :: IO Word32
benchmark = do
  value <- runApplication
  value `seq` performGC
  pure (fromIntegral value)

runApplication :: IO Int
runApplication = do
  scratch <- newArray (0, 22) 0 :: IO (IOUArray Int Int)
  v_head_edge <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  v_edge_next <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_target_node <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_degrees <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  v_order_id <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  v_queue <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  v_candidates <- newArray (0, 383) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      ifIO predicate yes no = do
        condition <- liftIO predicate
        if condition then yes else no

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
        whileIO (liftA2 (<) (readArray scratch 1) (pure (24 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (384 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_head_edge)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_degrees)
            liftIO $ liftA2 (,) (readArray scratch 2) (fmap negate (pure (1 :: Int))) >>= uncurry (writeArray v_order_id)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (384 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
            whileIO (liftA2 (<) (readArray scratch 4) (pure (3 :: Int))) $ do
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (liftA2 (+) (readArray scratch 4) (pure (7 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (liftA2 (*) (readArray scratch 4) (pure (17 :: Int)))) (pure (79 :: Int)))) (pure (384 :: Int))) >>= writeArray scratch 5
              ifIO (liftA2 (==) (readArray scratch 4) (pure (0 :: Int))) (do
                liftIO $ (liftA2 rem (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) (pure (384 :: Int))) >>= writeArray scratch 5
                pure ()) (do
                pure ())
              liftIO $ liftA2 (,) (readArray scratch 3) (readArray scratch 5) >>= uncurry (writeArray v_target_node)
              liftIO $ liftA2 (,) (readArray scratch 3) (((readArray scratch 2) >>= readArray v_head_edge)) >>= uncurry (writeArray v_edge_next)
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= uncurry (writeArray v_head_edge)
              liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) (readArray scratch 2) >>= uncurry (writeArray v_target_node)
              liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) (((readArray scratch 5) >>= readArray v_head_edge)) >>= uncurry (writeArray v_edge_next)
              liftIO $ liftA2 (,) (readArray scratch 5) (liftA2 (+) (readArray scratch 3) (pure (2 :: Int))) >>= uncurry (writeArray v_head_edge)
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_degrees)) (pure (1 :: Int))) >>= uncurry (writeArray v_degrees)
              liftIO $ liftA2 (,) (readArray scratch 5) (liftA2 (+) (((readArray scratch 5) >>= readArray v_degrees)) (pure (1 :: Int))) >>= uncurry (writeArray v_degrees)
              liftIO $ (liftA2 (+) (readArray scratch 3) (pure (2 :: Int))) >>= writeArray scratch 3
              liftIO $ (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (384 :: Int))) $ do
            ifIO (liftA2 (<) (((readArray scratch 2) >>= readArray v_degrees)) (((readArray scratch 6) >>= readArray v_degrees))) (do
              liftIO $ (readArray scratch 2) >>= writeArray scratch 6
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 8
          liftIO $ liftA2 (,) (readArray scratch 6) (pure (0 :: Int)) >>= uncurry (writeArray v_order_id)
          liftIO $ liftA2 (,) (pure (0 :: Int)) (readArray scratch 6) >>= uncurry (writeArray v_queue)
          whileIO (liftA2 (<) (readArray scratch 7) (readArray scratch 8)) $ do
            liftIO $ (((readArray scratch 7) >>= readArray v_queue)) >>= writeArray scratch 2
            liftIO $ (((readArray scratch 2) >>= readArray v_head_edge)) >>= writeArray scratch 3
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
            whileIO (liftA2 (>) (readArray scratch 3) (pure (0 :: Int))) $ do
              liftIO $ (((liftA2 (-) (readArray scratch 3) (pure (1 :: Int))) >>= readArray v_target_node)) >>= writeArray scratch 10
              ifIO (liftA2 (<) (((readArray scratch 10) >>= readArray v_order_id)) (pure (0 :: Int))) (do
                liftIO $ liftA2 (,) (readArray scratch 10) (pure (0 :: Int)) >>= uncurry (writeArray v_order_id)
                liftIO $ (readArray scratch 9) >>= writeArray scratch 11
                liftIO $ (liftA2 (+) (liftA2 (*) (((readArray scratch 10) >>= readArray v_degrees)) (pure (384 :: Int))) (readArray scratch 10)) >>= writeArray scratch 12
                liftIO $ (pure (1 :: Int)) >>= writeArray scratch 13
                whileIO (((liftA2 (>) (readArray scratch 11) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>) (readArray scratch 13) (pure (0 :: Int))) else pure False)) $ do
                  liftIO $ (((liftA2 (-) (readArray scratch 11) (pure (1 :: Int))) >>= readArray v_candidates)) >>= writeArray scratch 14
                  ifIO (liftA2 (>) (liftA2 (+) (liftA2 (*) (((readArray scratch 14) >>= readArray v_degrees)) (pure (384 :: Int))) (readArray scratch 14)) (readArray scratch 12)) (do
                    liftIO $ liftA2 (,) (readArray scratch 11) (readArray scratch 14) >>= uncurry (writeArray v_candidates)
                    liftIO $ (liftA2 (-) (readArray scratch 11) (pure (1 :: Int))) >>= writeArray scratch 11
                    pure ()) (do
                    liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
                    pure ())
                  pure ()
                liftIO $ liftA2 (,) (readArray scratch 11) (readArray scratch 10) >>= uncurry (writeArray v_candidates)
                liftIO $ (liftA2 (+) (readArray scratch 9) (pure (1 :: Int))) >>= writeArray scratch 9
                pure ()) (do
                pure ())
              liftIO $ (((liftA2 (-) (readArray scratch 3) (pure (1 :: Int))) >>= readArray v_edge_next)) >>= writeArray scratch 3
              pure ()
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 15
            whileIO (liftA2 (<) (readArray scratch 15) (readArray scratch 9)) $ do
              liftIO $ (((readArray scratch 15) >>= readArray v_candidates)) >>= writeArray scratch 16
              liftIO $ liftA2 (,) (readArray scratch 16) (readArray scratch 8) >>= uncurry (writeArray v_order_id)
              liftIO $ liftA2 (,) (readArray scratch 8) (readArray scratch 16) >>= uncurry (writeArray v_queue)
              liftIO $ (liftA2 (+) (readArray scratch 8) (pure (1 :: Int))) >>= writeArray scratch 8
              liftIO $ (liftA2 (+) (readArray scratch 15) (pure (1 :: Int))) >>= writeArray scratch 15
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) >>= writeArray scratch 7
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 17
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 18
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 19
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (384 :: Int))) $ do
            liftIO $ (((readArray scratch 2) >>= readArray v_head_edge)) >>= writeArray scratch 3
            whileIO (liftA2 (>) (readArray scratch 3) (pure (0 :: Int))) $ do
              liftIO $ (((liftA2 (-) (readArray scratch 3) (pure (1 :: Int))) >>= readArray v_target_node)) >>= writeArray scratch 20
              liftIO $ (liftA2 (-) (readArray scratch 2) (readArray scratch 20)) >>= writeArray scratch 21
              liftIO $ (liftA2 (-) (((readArray scratch 2) >>= readArray v_order_id)) (((readArray scratch 20) >>= readArray v_order_id))) >>= writeArray scratch 22
              ifIO (liftA2 (<) (readArray scratch 21) (pure (0 :: Int))) (do
                liftIO $ (liftA2 (-) (pure (0 :: Int)) (readArray scratch 21)) >>= writeArray scratch 21
                pure ()) (do
                pure ())
              ifIO (liftA2 (<) (readArray scratch 22) (pure (0 :: Int))) (do
                liftIO $ (liftA2 (-) (pure (0 :: Int)) (readArray scratch 22)) >>= writeArray scratch 22
                pure ()) (do
                pure ())
              ifIO (liftA2 (>) (readArray scratch 21) (readArray scratch 17)) (do
                liftIO $ (readArray scratch 21) >>= writeArray scratch 17
                pure ()) (do
                pure ())
              ifIO (liftA2 (>) (readArray scratch 22) (readArray scratch 18)) (do
                liftIO $ (readArray scratch 22) >>= writeArray scratch 18
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 19) (readArray scratch 22)) >>= writeArray scratch 19
              liftIO $ (((liftA2 (-) (readArray scratch 3) (pure (1 :: Int))) >>= readArray v_edge_next)) >>= writeArray scratch 3
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 17) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 18) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 19) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
