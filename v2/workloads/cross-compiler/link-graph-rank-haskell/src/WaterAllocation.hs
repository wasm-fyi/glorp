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
  scratch <- newArray (0, 13) 0 :: IO (IOUArray Int Int)
  v_offsets <- newArray (0, 768) 0 :: IO (IOUArray Int Int)
  v_links <- newArray (0, 6911) 0 :: IO (IOUArray Int Int)
  v_rank_scores <- newArray (0, 767) 0 :: IO (IOUArray Int Int)
  v_next_scores <- newArray (0, 767) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (8 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 2) (pure (768 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 3) >>= uncurry (writeArray v_offsets)
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (7 :: Int))) (liftA2 quot (readArray scratch 2) (pure (11 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (3 :: Int)))) (pure (10 :: Int))) >>= writeArray scratch 4
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
            whileIO (liftA2 (<) (readArray scratch 5) (readArray scratch 4)) $ do
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (13 :: Int))) (liftA2 (*) (liftA2 (*) (readArray scratch 5) (readArray scratch 5)) (pure (31 :: Int)))) (liftA2 (*) (readArray scratch 5) (liftA2 (+) (readArray scratch 1) (pure (47 :: Int))))) (liftA2 (*) (readArray scratch 1) (pure (11 :: Int)))) (pure (768 :: Int))) >>= writeArray scratch 6
              ifIO (liftA2 (<) (readArray scratch 5) (pure (3 :: Int))) (do
                liftIO $ (liftA2 (+) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (24 :: Int))) (pure (24 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (7 :: Int))) (liftA2 (*) (readArray scratch 5) (pure (5 :: Int)))) (readArray scratch 1)) (pure (24 :: Int)))) >>= writeArray scratch 6
                pure ()) (do
                pure ())
              liftIO $ liftA2 (,) (readArray scratch 3) (readArray scratch 6) >>= uncurry (writeArray v_links)
              liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
              liftIO $ (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) >>= writeArray scratch 5
              pure ()
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (10000 :: Int)) >>= uncurry (writeArray v_rank_scores)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ liftA2 (,) (pure (768 :: Int)) (readArray scratch 3) >>= uncurry (writeArray v_offsets)
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
          whileIO (liftA2 (<) (readArray scratch 7) (pure (36 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
            whileIO (liftA2 (<) (readArray scratch 2) (pure (768 :: Int))) $ do
              liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_next_scores)
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
              pure ()
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
            whileIO (liftA2 (<) (readArray scratch 2) (pure (768 :: Int))) $ do
              liftIO $ (((readArray scratch 2) >>= readArray v_offsets)) >>= writeArray scratch 9
              liftIO $ (((liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= readArray v_offsets)) >>= writeArray scratch 10
              ifIO (liftA2 (==) (readArray scratch 9) (readArray scratch 10)) (do
                liftIO $ (liftA2 (+) (readArray scratch 8) (((readArray scratch 2) >>= readArray v_rank_scores))) >>= writeArray scratch 8
                pure ()) (do
                liftIO $ (((readArray scratch 2) >>= readArray v_rank_scores)) >>= writeArray scratch 11
                liftIO $ (liftA2 quot (readArray scratch 11) (liftA2 (-) (readArray scratch 10) (readArray scratch 9))) >>= writeArray scratch 12
                whileIO (liftA2 (<) (readArray scratch 9) (readArray scratch 10)) $ do
                  liftIO $ (((readArray scratch 9) >>= readArray v_links)) >>= writeArray scratch 13
                  liftIO $ liftA2 (,) (readArray scratch 13) (liftA2 (+) (((readArray scratch 13) >>= readArray v_next_scores)) (readArray scratch 12)) >>= uncurry (writeArray v_next_scores)
                  liftIO $ (liftA2 (+) (readArray scratch 9) (pure (1 :: Int))) >>= writeArray scratch 9
                  pure ()
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
              pure ()
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
            whileIO (liftA2 (<) (readArray scratch 2) (pure (768 :: Int))) $ do
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (pure (1300 :: Int)) (liftA2 quot (liftA2 (*) (liftA2 (+) (((readArray scratch 2) >>= readArray v_next_scores)) (liftA2 quot (readArray scratch 8) (pure (768 :: Int)))) (pure (87 :: Int))) (pure (100 :: Int)))) >>= uncurry (writeArray v_rank_scores)
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
              pure ()
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 8) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) >>= writeArray scratch 7
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (768 :: Int))) $ do
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (((readArray scratch 2) >>= readArray v_rank_scores)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
