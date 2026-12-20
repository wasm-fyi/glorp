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
  scratch <- newArray (0, 19) 0 :: IO (IOUArray Int Int)
  v_inputs <- newArray (0, 2047) 0 :: IO (IOUArray Int Int)
  v_rev_start <- newArray (0, 512) 0 :: IO (IOUArray Int Int)
  v_reverse_next <- newArray (0, 512) 0 :: IO (IOUArray Int Int)
  v_reverse_edge <- newArray (0, 2047) 0 :: IO (IOUArray Int Int)
  v_visited <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  v_component_label <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  v_vertex_stack <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  v_edge_stack <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  v_finish_order <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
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
          whileIO (liftA2 (<=) (readArray scratch 2) (pure (512 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_rev_start)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (512 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_visited)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_component_label)
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
            whileIO (liftA2 (<) (readArray scratch 3) (pure (4 :: Int))) $ do
              liftIO $ (liftA2 (+) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (32 :: Int))) (pure (32 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (liftA2 (+) (readArray scratch 3) (pure (3 :: Int)))) (liftA2 (*) (readArray scratch 3) (pure (17 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (11 :: Int)))) (pure (32 :: Int)))) >>= writeArray scratch 4
              ifIO (((liftA2 (==) (readArray scratch 3) (pure (3 :: Int))) >>= \pass -> if pass then (((liftA2 (<) (readArray scratch 2) (pure (480 :: Int))) >>= \pass -> if pass then (liftA2 (==) (liftA2 rem (liftA2 (+) (readArray scratch 2) (readArray scratch 1)) (pure (19 :: Int))) (pure (0 :: Int))) else pure False)) else pure False)) (do
                liftIO $ (liftA2 (+) (readArray scratch 4) (pure (32 :: Int))) >>= writeArray scratch 4
                pure ()) (do
                pure ())
              liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (4 :: Int))) (readArray scratch 3)) (readArray scratch 4) >>= uncurry (writeArray v_inputs)
              liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) (liftA2 (+) (((liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= readArray v_rev_start)) (pure (1 :: Int))) >>= uncurry (writeArray v_rev_start)
              liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (512 :: Int))) $ do
            liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) (liftA2 (+) (((liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= readArray v_rev_start)) (((readArray scratch 2) >>= readArray v_rev_start))) >>= uncurry (writeArray v_rev_start)
            liftIO $ liftA2 (,) (readArray scratch 2) (((readArray scratch 2) >>= readArray v_rev_start)) >>= uncurry (writeArray v_reverse_next)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
          whileIO (liftA2 (<) (readArray scratch 5) (pure (2048 :: Int))) $ do
            liftIO $ (((readArray scratch 5) >>= readArray v_inputs)) >>= writeArray scratch 6
            liftIO $ (((readArray scratch 6) >>= readArray v_reverse_next)) >>= writeArray scratch 7
            liftIO $ liftA2 (,) (readArray scratch 7) (liftA2 quot (readArray scratch 5) (pure (4 :: Int))) >>= uncurry (writeArray v_reverse_edge)
            liftIO $ liftA2 (,) (readArray scratch 6) (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) >>= uncurry (writeArray v_reverse_next)
            liftIO $ (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) >>= writeArray scratch 5
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
          whileIO (liftA2 (<) (readArray scratch 9) (pure (512 :: Int))) $ do
            ifIO (liftA2 (==) (((readArray scratch 9) >>= readArray v_visited)) (pure (0 :: Int))) (do
              liftIO $ liftA2 (,) (readArray scratch 9) (pure (1 :: Int)) >>= uncurry (writeArray v_visited)
              liftIO $ liftA2 (,) (pure (0 :: Int)) (readArray scratch 9) >>= uncurry (writeArray v_vertex_stack)
              liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray v_edge_stack)
              liftIO $ (pure (1 :: Int)) >>= writeArray scratch 10
              whileIO (liftA2 (>) (readArray scratch 10) (pure (0 :: Int))) $ do
                liftIO $ (((liftA2 (-) (readArray scratch 10) (pure (1 :: Int))) >>= readArray v_vertex_stack)) >>= writeArray scratch 2
                liftIO $ (((liftA2 (-) (readArray scratch 10) (pure (1 :: Int))) >>= readArray v_edge_stack)) >>= writeArray scratch 11
                ifIO (liftA2 (==) (readArray scratch 11) (pure (4 :: Int))) (do
                  liftIO $ liftA2 (,) (readArray scratch 8) (readArray scratch 2) >>= uncurry (writeArray v_finish_order)
                  liftIO $ (liftA2 (+) (readArray scratch 8) (pure (1 :: Int))) >>= writeArray scratch 8
                  liftIO $ (liftA2 (-) (readArray scratch 10) (pure (1 :: Int))) >>= writeArray scratch 10
                  pure ()) (do
                  liftIO $ liftA2 (,) (liftA2 (-) (readArray scratch 10) (pure (1 :: Int))) (liftA2 (+) (readArray scratch 11) (pure (1 :: Int))) >>= uncurry (writeArray v_edge_stack)
                  liftIO $ (((liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (4 :: Int))) (readArray scratch 11)) >>= readArray v_inputs)) >>= writeArray scratch 12
                  ifIO (liftA2 (==) (((readArray scratch 12) >>= readArray v_visited)) (pure (0 :: Int))) (do
                    liftIO $ liftA2 (,) (readArray scratch 12) (pure (1 :: Int)) >>= uncurry (writeArray v_visited)
                    liftIO $ liftA2 (,) (readArray scratch 10) (readArray scratch 12) >>= uncurry (writeArray v_vertex_stack)
                    liftIO $ liftA2 (,) (readArray scratch 10) (pure (0 :: Int)) >>= uncurry (writeArray v_edge_stack)
                    liftIO $ (liftA2 (+) (readArray scratch 10) (pure (1 :: Int))) >>= writeArray scratch 10
                    pure ()) (do
                    pure ())
                  pure ())
                pure ()
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readArray scratch 9) (pure (1 :: Int))) >>= writeArray scratch 9
            pure ()
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 13
          whileIO (liftA2 (>) (readArray scratch 8) (pure (0 :: Int))) $ do
            liftIO $ (liftA2 (-) (readArray scratch 8) (pure (1 :: Int))) >>= writeArray scratch 8
            liftIO $ (((readArray scratch 8) >>= readArray v_finish_order)) >>= writeArray scratch 9
            ifIO (liftA2 (==) (((readArray scratch 9) >>= readArray v_component_label)) (pure (0 :: Int))) (do
              liftIO $ liftA2 (,) (readArray scratch 9) (readArray scratch 13) >>= uncurry (writeArray v_component_label)
              liftIO $ liftA2 (,) (pure (0 :: Int)) (readArray scratch 9) >>= uncurry (writeArray v_vertex_stack)
              liftIO $ (pure (1 :: Int)) >>= writeArray scratch 14
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 15
              liftIO $ (readArray scratch 9) >>= writeArray scratch 16
              whileIO (liftA2 (>) (readArray scratch 14) (pure (0 :: Int))) $ do
                liftIO $ (liftA2 (-) (readArray scratch 14) (pure (1 :: Int))) >>= writeArray scratch 14
                liftIO $ (((readArray scratch 14) >>= readArray v_vertex_stack)) >>= writeArray scratch 2
                liftIO $ (liftA2 (+) (readArray scratch 15) (pure (1 :: Int))) >>= writeArray scratch 15
                ifIO (liftA2 (<) (readArray scratch 2) (readArray scratch 16)) (do
                  liftIO $ (readArray scratch 2) >>= writeArray scratch 16
                  pure ()) (do
                  pure ())
                liftIO $ (((readArray scratch 2) >>= readArray v_rev_start)) >>= writeArray scratch 5
                liftIO $ (((liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= readArray v_rev_start)) >>= writeArray scratch 17
                whileIO (liftA2 (<) (readArray scratch 5) (readArray scratch 17)) $ do
                  liftIO $ (((readArray scratch 5) >>= readArray v_reverse_edge)) >>= writeArray scratch 18
                  ifIO (liftA2 (==) (((readArray scratch 18) >>= readArray v_component_label)) (pure (0 :: Int))) (do
                    liftIO $ liftA2 (,) (readArray scratch 18) (readArray scratch 13) >>= uncurry (writeArray v_component_label)
                    liftIO $ liftA2 (,) (readArray scratch 14) (readArray scratch 18) >>= uncurry (writeArray v_vertex_stack)
                    liftIO $ (liftA2 (+) (readArray scratch 14) (pure (1 :: Int))) >>= writeArray scratch 14
                    pure ()) (do
                    pure ())
                  liftIO $ (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) >>= writeArray scratch 5
                  pure ()
                pure ()
              liftIO $ liftA2 (,) (readArray scratch 16) (liftA2 (+) (pure (512 :: Int)) (liftA2 (*) (readArray scratch 15) (pure (1024 :: Int)))) >>= uncurry (writeArray v_component_label)
              liftIO $ (liftA2 (+) (readArray scratch 13) (pure (1 :: Int))) >>= writeArray scratch 13
              pure ()) (do
              pure ())
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (512 :: Int))) $ do
            ifIO (liftA2 (>) (((readArray scratch 2) >>= readArray v_component_label)) (pure (512 :: Int))) (do
              liftIO $ (((readArray scratch 2) >>= readArray v_component_label)) >>= writeArray scratch 19
              liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 2) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
              liftIO $ (((readArray scratch 0) >>= \arg_0 -> (liftA2 quot (readArray scratch 19) (pure (1024 :: Int))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
