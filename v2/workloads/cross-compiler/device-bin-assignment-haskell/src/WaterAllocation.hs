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
  scratch <- newArray (0, 16) 0 :: IO (IOUArray Int Int)
  v_cost_matrix <- newArray (0, 4224) 0 :: IO (IOUArray Int Int)
  v_row_potential <- newArray (0, 64) 0 :: IO (IOUArray Int Int)
  v_col_potential <- newArray (0, 64) 0 :: IO (IOUArray Int Int)
  v_assignment <- newArray (0, 64) 0 :: IO (IOUArray Int Int)
  v_predecessor <- newArray (0, 64) 0 :: IO (IOUArray Int Int)
  v_best_slack <- newArray (0, 64) 0 :: IO (IOUArray Int Int)
  v_visited <- newArray (0, 64) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (22 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<=) (readArray scratch 2) (pure (64 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_assignment)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_row_potential)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_col_potential)
            liftIO $ (pure (1 :: Int)) >>= writeArray scratch 3
            whileIO (liftA2 (<=) (readArray scratch 3) (pure (64 :: Int))) $ do
              liftIO $ (liftA2 (-) (readArray scratch 2) (readArray scratch 3)) >>= writeArray scratch 4
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (19 :: Int))) (liftA2 (*) (readArray scratch 3) (pure (31 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (pure (103 :: Int))) >>= writeArray scratch 5
              liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (65 :: Int))) (readArray scratch 3)) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (readArray scratch 4)) (readArray scratch 5)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (readArray scratch 3)) (readArray scratch 1)) (pure (127 :: Int)))) >>= uncurry (writeArray v_cost_matrix)
              liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<=) (readArray scratch 2) (pure (64 :: Int))) $ do
            liftIO $ liftA2 (,) (pure (0 :: Int)) (readArray scratch 2) >>= uncurry (writeArray v_assignment)
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
            whileIO (liftA2 (<=) (readArray scratch 7) (pure (64 :: Int))) $ do
              liftIO $ liftA2 (,) (readArray scratch 7) (pure (0 :: Int)) >>= uncurry (writeArray v_visited)
              liftIO $ liftA2 (,) (readArray scratch 7) (pure (1000000 :: Int)) >>= uncurry (writeArray v_best_slack)
              liftIO $ (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) >>= writeArray scratch 7
              pure ()
            liftIO $ (pure (1 :: Int)) >>= writeArray scratch 8
            whileIO (liftA2 (>) (readArray scratch 8) (pure (0 :: Int))) $ do
              liftIO $ liftA2 (,) (readArray scratch 6) (pure (1 :: Int)) >>= uncurry (writeArray v_visited)
              liftIO $ (((readArray scratch 6) >>= readArray v_assignment)) >>= writeArray scratch 9
              liftIO $ (pure (1000000 :: Int)) >>= writeArray scratch 10
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
              liftIO $ (pure (1 :: Int)) >>= writeArray scratch 7
              whileIO (liftA2 (<=) (readArray scratch 7) (pure (64 :: Int))) $ do
                ifIO (liftA2 (==) (((readArray scratch 7) >>= readArray v_visited)) (pure (0 :: Int))) (do
                  liftIO $ (liftA2 (-) (liftA2 (-) (((liftA2 (+) (liftA2 (*) (readArray scratch 9) (pure (65 :: Int))) (readArray scratch 7)) >>= readArray v_cost_matrix)) (((readArray scratch 9) >>= readArray v_row_potential))) (((readArray scratch 7) >>= readArray v_col_potential))) >>= writeArray scratch 12
                  ifIO (liftA2 (<) (readArray scratch 12) (((readArray scratch 7) >>= readArray v_best_slack))) (do
                    liftIO $ liftA2 (,) (readArray scratch 7) (readArray scratch 12) >>= uncurry (writeArray v_best_slack)
                    liftIO $ liftA2 (,) (readArray scratch 7) (readArray scratch 6) >>= uncurry (writeArray v_predecessor)
                    pure ()) (do
                    pure ())
                  ifIO (liftA2 (<) (((readArray scratch 7) >>= readArray v_best_slack)) (readArray scratch 10)) (do
                    liftIO $ (((readArray scratch 7) >>= readArray v_best_slack)) >>= writeArray scratch 10
                    liftIO $ (readArray scratch 7) >>= writeArray scratch 11
                    pure ()) (do
                    pure ())
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) >>= writeArray scratch 7
                pure ()
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
              whileIO (liftA2 (<=) (readArray scratch 7) (pure (64 :: Int))) $ do
                ifIO (liftA2 (>) (((readArray scratch 7) >>= readArray v_visited)) (pure (0 :: Int))) (do
                  liftIO $ (((readArray scratch 7) >>= readArray v_assignment)) >>= writeArray scratch 13
                  liftIO $ liftA2 (,) (readArray scratch 13) (liftA2 (+) (((readArray scratch 13) >>= readArray v_row_potential)) (readArray scratch 10)) >>= uncurry (writeArray v_row_potential)
                  liftIO $ liftA2 (,) (readArray scratch 7) (liftA2 (-) (((readArray scratch 7) >>= readArray v_col_potential)) (readArray scratch 10)) >>= uncurry (writeArray v_col_potential)
                  pure ()) (do
                  liftIO $ liftA2 (,) (readArray scratch 7) (liftA2 (-) (((readArray scratch 7) >>= readArray v_best_slack)) (readArray scratch 10)) >>= uncurry (writeArray v_best_slack)
                  pure ())
                liftIO $ (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) >>= writeArray scratch 7
                pure ()
              liftIO $ (readArray scratch 11) >>= writeArray scratch 6
              ifIO (liftA2 (==) (((readArray scratch 6) >>= readArray v_assignment)) (pure (0 :: Int))) (do
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
                pure ()) (do
                pure ())
              pure ()
            whileIO (liftA2 (>) (readArray scratch 6) (pure (0 :: Int))) $ do
              liftIO $ (((readArray scratch 6) >>= readArray v_predecessor)) >>= writeArray scratch 14
              liftIO $ liftA2 (,) (readArray scratch 6) (((readArray scratch 14) >>= readArray v_assignment)) >>= uncurry (writeArray v_assignment)
              liftIO $ (readArray scratch 14) >>= writeArray scratch 6
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 15
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 16
          whileIO (liftA2 (<=) (readArray scratch 15) (pure (64 :: Int))) $ do
            liftIO $ (((readArray scratch 15) >>= readArray v_assignment)) >>= writeArray scratch 2
            liftIO $ (liftA2 (+) (readArray scratch 16) (((liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (65 :: Int))) (readArray scratch 15)) >>= readArray v_cost_matrix))) >>= writeArray scratch 16
            liftIO $ (liftA2 (+) (readArray scratch 15) (pure (1 :: Int))) >>= writeArray scratch 15
            pure ()
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 16) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
