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
  v_x_points <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  v_y_points <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  v_next_x <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  v_next_y <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (28 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (576 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
            whileIO (liftA2 (<) (readArray scratch 3) (pure (3 :: Int))) $ do
              liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (173 :: Int))) (liftA2 (*) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (17 :: Int))) (readArray scratch 3)) (pure (31 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (liftA2 (*) (readArray scratch 3) (pure (137 :: Int)))) (pure (384 :: Int))) >>= uncurry (writeArray v_x_points)
              liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (131 :: Int))) (liftA2 (*) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (19 :: Int))) (readArray scratch 3)) (pure (17 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (43 :: Int)))) (liftA2 (*) (readArray scratch 3) (pure (163 :: Int)))) (pure (384 :: Int))) >>= uncurry (writeArray v_y_points)
              liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
              pure ()
            liftIO $ (pure (3 :: Int)) >>= writeArray scratch 4
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
            whileIO (((liftA2 (<) (readArray scratch 5) (pure (4 :: Int))) >>= \pass -> if pass then (liftA2 (>) (readArray scratch 4) (pure (0 :: Int))) else pure False)) $ do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
              liftIO $ (liftA2 rem (readArray scratch 5) (pure (2 :: Int))) >>= writeArray scratch 7
              liftIO $ (pure (64 :: Int)) >>= writeArray scratch 8
              liftIO $ (pure (1 :: Int)) >>= writeArray scratch 9
              ifIO (liftA2 (>) (readArray scratch 5) (pure (1 :: Int))) (do
                liftIO $ (pure (320 :: Int)) >>= writeArray scratch 8
                liftIO $ (fmap negate (pure (1 :: Int))) >>= writeArray scratch 9
                pure ()) (do
                pure ())
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
              whileIO (liftA2 (<) (readArray scratch 3) (readArray scratch 4)) $ do
                liftIO $ (liftA2 rem (liftA2 (-) (liftA2 (+) (readArray scratch 3) (readArray scratch 4)) (pure (1 :: Int))) (readArray scratch 4)) >>= writeArray scratch 10
                liftIO $ (((readArray scratch 10) >>= readArray v_x_points)) >>= writeArray scratch 11
                liftIO $ (((readArray scratch 3) >>= readArray v_x_points)) >>= writeArray scratch 12
                liftIO $ (((readArray scratch 10) >>= readArray v_y_points)) >>= writeArray scratch 13
                liftIO $ (((readArray scratch 3) >>= readArray v_y_points)) >>= writeArray scratch 14
                ifIO (liftA2 (==) (readArray scratch 7) (pure (1 :: Int))) (do
                  liftIO $ (((readArray scratch 10) >>= readArray v_y_points)) >>= writeArray scratch 11
                  liftIO $ (((readArray scratch 3) >>= readArray v_y_points)) >>= writeArray scratch 12
                  liftIO $ (((readArray scratch 10) >>= readArray v_x_points)) >>= writeArray scratch 13
                  liftIO $ (((readArray scratch 3) >>= readArray v_x_points)) >>= writeArray scratch 14
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 (*) (liftA2 (-) (readArray scratch 11) (readArray scratch 8)) (readArray scratch 9)) >>= writeArray scratch 15
                liftIO $ (liftA2 (*) (liftA2 (-) (readArray scratch 12) (readArray scratch 8)) (readArray scratch 9)) >>= writeArray scratch 16
                ifIO (((((liftA2 (<) (readArray scratch 15) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>=) (readArray scratch 16) (pure (0 :: Int))) else pure False)) >>= \pass -> if pass then pure True else (((liftA2 (>=) (readArray scratch 15) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (<) (readArray scratch 16) (pure (0 :: Int))) else pure False)))) (do
                  liftIO $ (liftA2 (+) (readArray scratch 13) (liftA2 quot (liftA2 (*) (liftA2 (-) (readArray scratch 14) (readArray scratch 13)) (liftA2 (-) (readArray scratch 8) (readArray scratch 11))) (liftA2 (-) (readArray scratch 12) (readArray scratch 11)))) >>= writeArray scratch 17
                  ifIO (liftA2 (==) (readArray scratch 7) (pure (0 :: Int))) (do
                    liftIO $ liftA2 (,) (readArray scratch 6) (readArray scratch 8) >>= uncurry (writeArray v_next_x)
                    liftIO $ liftA2 (,) (readArray scratch 6) (readArray scratch 17) >>= uncurry (writeArray v_next_y)
                    pure ()) (do
                    liftIO $ liftA2 (,) (readArray scratch 6) (readArray scratch 17) >>= uncurry (writeArray v_next_x)
                    liftIO $ liftA2 (,) (readArray scratch 6) (readArray scratch 8) >>= uncurry (writeArray v_next_y)
                    pure ())
                  liftIO $ (liftA2 (+) (readArray scratch 6) (pure (1 :: Int))) >>= writeArray scratch 6
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (>=) (readArray scratch 16) (pure (0 :: Int))) (do
                  liftIO $ liftA2 (,) (readArray scratch 6) (((readArray scratch 3) >>= readArray v_x_points)) >>= uncurry (writeArray v_next_x)
                  liftIO $ liftA2 (,) (readArray scratch 6) (((readArray scratch 3) >>= readArray v_y_points)) >>= uncurry (writeArray v_next_y)
                  liftIO $ (liftA2 (+) (readArray scratch 6) (pure (1 :: Int))) >>= writeArray scratch 6
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
                pure ()
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
              whileIO (liftA2 (<) (readArray scratch 3) (readArray scratch 6)) $ do
                liftIO $ liftA2 (,) (readArray scratch 3) (((readArray scratch 3) >>= readArray v_next_x)) >>= uncurry (writeArray v_x_points)
                liftIO $ liftA2 (,) (readArray scratch 3) (((readArray scratch 3) >>= readArray v_next_y)) >>= uncurry (writeArray v_y_points)
                liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
                pure ()
              liftIO $ (readArray scratch 6) >>= writeArray scratch 4
              liftIO $ (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) >>= writeArray scratch 5
              pure ()
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 18
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
            whileIO (liftA2 (<) (readArray scratch 3) (readArray scratch 4)) $ do
              liftIO $ (liftA2 rem (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) (readArray scratch 4)) >>= writeArray scratch 19
              liftIO $ (liftA2 (-) (liftA2 (+) (readArray scratch 18) (liftA2 (*) (((readArray scratch 3) >>= readArray v_x_points)) (((readArray scratch 19) >>= readArray v_y_points)))) (liftA2 (*) (((readArray scratch 19) >>= readArray v_x_points)) (((readArray scratch 3) >>= readArray v_y_points)))) >>= writeArray scratch 18
              liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
              pure ()
            ifIO (liftA2 (<) (readArray scratch 18) (pure (0 :: Int))) (do
              liftIO $ (liftA2 (-) (pure (0 :: Int)) (readArray scratch 18)) >>= writeArray scratch 18
              pure ()) (do
              pure ())
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 4) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 18) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
