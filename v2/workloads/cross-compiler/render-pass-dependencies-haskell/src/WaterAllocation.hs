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
  scratch <- newArray (0, 10) 0 :: IO (IOUArray Int Int)
  v_consumers <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_edge_next <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_head_out <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  v_indegree <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  v_earliest <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  v_durations <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  v_pending <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (32 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (1024 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_head_out)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_indegree)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_earliest)
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (19 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (17 :: Int))) (pure (31 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (pure (57 :: Int)))) >>= uncurry (writeArray v_durations)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (1024 :: Int))) $ do
            liftIO $ (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (11 :: Int)))) (pure (3 :: Int)))) >>= writeArray scratch 4
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
            whileIO (liftA2 (<) (readArray scratch 5) (readArray scratch 4)) $ do
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (liftA2 (+) (pure (19 :: Int)) (readArray scratch 5))) (liftA2 (*) (readArray scratch 1) (liftA2 (+) (pure (13 :: Int)) (liftA2 (*) (readArray scratch 5) (pure (19 :: Int)))))) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (31 :: Int))) (pure (11 :: Int)))) (readArray scratch 2)) >>= writeArray scratch 6
              liftIO $ liftA2 (,) (readArray scratch 3) (readArray scratch 2) >>= uncurry (writeArray v_consumers)
              liftIO $ liftA2 (,) (readArray scratch 3) (((readArray scratch 6) >>= readArray v_head_out)) >>= uncurry (writeArray v_edge_next)
              liftIO $ liftA2 (,) (readArray scratch 6) (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= uncurry (writeArray v_head_out)
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_indegree)) (pure (1 :: Int))) >>= uncurry (writeArray v_indegree)
              liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
              liftIO $ (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) >>= writeArray scratch 5
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 8
          liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray v_pending)
          whileIO (liftA2 (<) (readArray scratch 7) (readArray scratch 8)) $ do
            liftIO $ (((readArray scratch 7) >>= readArray v_pending)) >>= writeArray scratch 2
            liftIO $ (((readArray scratch 2) >>= readArray v_head_out)) >>= writeArray scratch 3
            liftIO $ (liftA2 (+) (((readArray scratch 2) >>= readArray v_earliest)) (((readArray scratch 2) >>= readArray v_durations))) >>= writeArray scratch 9
            whileIO (liftA2 (>) (readArray scratch 3) (pure (0 :: Int))) $ do
              liftIO $ (((liftA2 (-) (readArray scratch 3) (pure (1 :: Int))) >>= readArray v_consumers)) >>= writeArray scratch 10
              ifIO (liftA2 (>) (readArray scratch 9) (((readArray scratch 10) >>= readArray v_earliest))) (do
                liftIO $ liftA2 (,) (readArray scratch 10) (readArray scratch 9) >>= uncurry (writeArray v_earliest)
                pure ()) (do
                pure ())
              liftIO $ liftA2 (,) (readArray scratch 10) (liftA2 (-) (((readArray scratch 10) >>= readArray v_indegree)) (pure (1 :: Int))) >>= uncurry (writeArray v_indegree)
              ifIO (liftA2 (==) (((readArray scratch 10) >>= readArray v_indegree)) (pure (0 :: Int))) (do
                liftIO $ liftA2 (,) (readArray scratch 8) (readArray scratch 10) >>= uncurry (writeArray v_pending)
                liftIO $ (liftA2 (+) (readArray scratch 8) (pure (1 :: Int))) >>= writeArray scratch 8
                pure ()) (do
                pure ())
              liftIO $ (((liftA2 (-) (readArray scratch 3) (pure (1 :: Int))) >>= readArray v_edge_next)) >>= writeArray scratch 3
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) >>= writeArray scratch 7
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (1024 :: Int))) $ do
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (((readArray scratch 2) >>= readArray v_earliest)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 8) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
