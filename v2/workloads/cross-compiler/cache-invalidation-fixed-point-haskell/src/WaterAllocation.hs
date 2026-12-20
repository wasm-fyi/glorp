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
  v_dependency_left <- newArray (0, 1359) 0 :: IO (IOUArray Int Int)
  v_dependency_right <- newArray (0, 1359) 0 :: IO (IOUArray Int Int)
  v_invalidation <- newArray (0, 1359) 0 :: IO (IOUArray Int Int)
  v_visited_pass <- newArray (0, 1359) 0 :: IO (IOUArray Int Int)
  v_job_duration <- newArray (0, 1359) 0 :: IO (IOUArray Int Int)
  v_schedule <- newArray (0, 1359) 0 :: IO (IOUArray Int Int)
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
          whileIO (liftA2 (<) (readArray scratch 2) (pure (1360 :: Int))) $ do
            liftIO $ (liftA2 quot (readArray scratch 2) (pure (16 :: Int))) >>= writeArray scratch 3
            ifIO (liftA2 (==) (readArray scratch 3) (pure (0 :: Int))) (do
              liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 2) >>= uncurry (writeArray v_dependency_left)
              liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 2) >>= uncurry (writeArray v_dependency_right)
              pure ()) (do
              liftIO $ (liftA2 (*) (liftA2 (-) (readArray scratch 3) (pure (1 :: Int))) (pure (16 :: Int))) >>= writeArray scratch 4
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (17 :: Int)))) (pure (16 :: Int))) >>= writeArray scratch 5
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (readArray scratch 4) (readArray scratch 5)) >>= uncurry (writeArray v_dependency_left)
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (readArray scratch 4) (liftA2 rem (liftA2 (+) (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) (liftA2 rem (readArray scratch 3) (pure (11 :: Int)))) (pure (16 :: Int)))) >>= uncurry (writeArray v_dependency_right)
              pure ())
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_invalidation)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_visited_pass)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_schedule)
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (47 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int)))) (liftA2 (*) (readArray scratch 3) (pure (17 :: Int)))) (pure (59 :: Int)))) >>= uncurry (writeArray v_job_duration)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
          whileIO (liftA2 (<) (readArray scratch 6) (pure (4 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 6) (pure (47 :: Int)))) (liftA2 quot (readArray scratch 6) (pure (7 :: Int)))) (pure (16 :: Int))) >>= writeArray scratch 7
            liftIO $ liftA2 (,) (readArray scratch 7) (liftA2 (+) (readArray scratch 6) (pure (1 :: Int))) >>= uncurry (writeArray v_invalidation)
            liftIO $ (liftA2 (+) (pure (16 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 1) (pure (71 :: Int))) (liftA2 (*) (readArray scratch 6) (pure (13 :: Int)))) (pure (640 :: Int)))) >>= writeArray scratch 8
            liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 (+) (readArray scratch 6) (pure (1 :: Int))) >>= uncurry (writeArray v_invalidation)
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
            liftIO $ (pure (1 :: Int)) >>= writeArray scratch 10
            whileIO (liftA2 (>) (readArray scratch 10) (pure (0 :: Int))) $ do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
              liftIO $ (pure (1360 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (>) (readArray scratch 2) (pure (16 :: Int))) $ do
                liftIO $ (liftA2 (-) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
                ifIO (liftA2 (<) (((readArray scratch 2) >>= readArray v_invalidation)) (liftA2 (+) (readArray scratch 6) (pure (1 :: Int)))) (do
                  liftIO $ (((readArray scratch 2) >>= readArray v_dependency_left)) >>= writeArray scratch 11
                  liftIO $ (((readArray scratch 2) >>= readArray v_dependency_right)) >>= writeArray scratch 12
                  ifIO (((liftA2 (==) (((readArray scratch 11) >>= readArray v_invalidation)) (liftA2 (+) (readArray scratch 6) (pure (1 :: Int)))) >>= \pass -> if pass then pure True else (liftA2 (==) (((readArray scratch 12) >>= readArray v_invalidation)) (liftA2 (+) (readArray scratch 6) (pure (1 :: Int)))))) (do
                    liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (readArray scratch 6) (pure (1 :: Int))) >>= uncurry (writeArray v_invalidation)
                    liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (readArray scratch 9) (pure (1 :: Int))) >>= uncurry (writeArray v_visited_pass)
                    liftIO $ (liftA2 (+) (readArray scratch 10) (pure (1 :: Int))) >>= writeArray scratch 10
                    pure ()) (do
                    pure ())
                  pure ()) (do
                  pure ())
                pure ()
              liftIO $ (liftA2 (+) (readArray scratch 9) (pure (1 :: Int))) >>= writeArray scratch 9
              pure ()
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
            whileIO (liftA2 (<) (readArray scratch 2) (pure (1360 :: Int))) $ do
              ifIO (liftA2 (==) (((readArray scratch 2) >>= readArray v_invalidation)) (liftA2 (+) (readArray scratch 6) (pure (1 :: Int)))) (do
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 14
                ifIO (liftA2 (>=) (readArray scratch 2) (pure (16 :: Int))) (do
                  liftIO $ (((readArray scratch 2) >>= readArray v_dependency_left)) >>= writeArray scratch 15
                  liftIO $ (((readArray scratch 2) >>= readArray v_dependency_right)) >>= writeArray scratch 16
                  ifIO (liftA2 (==) (((readArray scratch 15) >>= readArray v_invalidation)) (liftA2 (+) (readArray scratch 6) (pure (1 :: Int)))) (do
                    liftIO $ (((readArray scratch 15) >>= readArray v_schedule)) >>= writeArray scratch 14
                    pure ()) (do
                    pure ())
                  ifIO (((liftA2 (==) (((readArray scratch 16) >>= readArray v_invalidation)) (liftA2 (+) (readArray scratch 6) (pure (1 :: Int)))) >>= \pass -> if pass then (liftA2 (>) (((readArray scratch 16) >>= readArray v_schedule)) (readArray scratch 14)) else pure False)) (do
                    liftIO $ (((readArray scratch 16) >>= readArray v_schedule)) >>= writeArray scratch 14
                    pure ()) (do
                    pure ())
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 (+) (readArray scratch 14) (((readArray scratch 2) >>= readArray v_job_duration))) >>= writeArray scratch 13
                liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 13) >>= uncurry (writeArray v_schedule)
                liftIO $ (((readArray scratch 0) >>= \arg_0 -> (liftA2 (+) (liftA2 (*) (pure (17 :: Int)) (readArray scratch 13)) (((readArray scratch 2) >>= readArray v_visited_pass))) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
                liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_visited_pass)
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
              pure ()
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 9) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 6) (pure (1 :: Int))) >>= writeArray scratch 6
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
