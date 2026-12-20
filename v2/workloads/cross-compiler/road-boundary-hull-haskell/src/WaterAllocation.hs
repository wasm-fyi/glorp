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
  scratch <- newArray (0, 17) 0 :: IO (IOUArray Int Int)
  v_x_values <- newArray (0, 767) 0 :: IO (IOUArray Int Int)
  v_y_values <- newArray (0, 767) 0 :: IO (IOUArray Int Int)
  v_bucket_head <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  v_bucket_next <- newArray (0, 768) 0 :: IO (IOUArray Int Int)
  v_hull_stack <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (26 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (1024 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_bucket_head)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<=) (readArray scratch 3) (pure (768 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (89 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int)))) (pure (1024 :: Int))) >>= writeArray scratch 2
            liftIO $ liftA2 (,) (readArray scratch 3) (((readArray scratch 2) >>= readArray v_bucket_head)) >>= uncurry (writeArray v_bucket_next)
            liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 3) >>= uncurry (writeArray v_bucket_head)
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 2) (pure (1024 :: Int))) $ do
            liftIO $ (((readArray scratch 2) >>= readArray v_bucket_head)) >>= writeArray scratch 4
            ifIO (liftA2 (>) (readArray scratch 4) (pure (0 :: Int))) (do
              liftIO $ liftA2 (,) (readArray scratch 3) (readArray scratch 2) >>= uncurry (writeArray v_x_values)
              liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (83 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 4) (pure (17 :: Int))) (pure (59 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (23 :: Int)))) (pure (1024 :: Int))) >>= uncurry (writeArray v_y_values)
              liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
          whileIO (liftA2 (<) (readArray scratch 6) (pure (2 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
            liftIO $ (readArray scratch 5) >>= writeArray scratch 8
            whileIO (liftA2 (<) (readArray scratch 7) (readArray scratch 3)) $ do
              liftIO $ (readArray scratch 7) >>= writeArray scratch 9
              ifIO (liftA2 (>) (readArray scratch 6) (pure (0 :: Int))) (do
                liftIO $ (liftA2 (-) (liftA2 (-) (readArray scratch 3) (readArray scratch 7)) (pure (1 :: Int))) >>= writeArray scratch 9
                pure ()) (do
                pure ())
              liftIO $ (pure (1 :: Int)) >>= writeArray scratch 10
              whileIO (((liftA2 (>=) (readArray scratch 5) (liftA2 (+) (readArray scratch 8) (pure (2 :: Int)))) >>= \pass -> if pass then (liftA2 (>) (readArray scratch 10) (pure (0 :: Int))) else pure False)) $ do
                liftIO $ (((liftA2 (-) (readArray scratch 5) (pure (2 :: Int))) >>= readArray v_hull_stack)) >>= writeArray scratch 11
                liftIO $ (((liftA2 (-) (readArray scratch 5) (pure (1 :: Int))) >>= readArray v_hull_stack)) >>= writeArray scratch 12
                liftIO $ (liftA2 (-) (liftA2 (*) (liftA2 (-) (((readArray scratch 12) >>= readArray v_x_values)) (((readArray scratch 11) >>= readArray v_x_values))) (liftA2 (-) (((readArray scratch 9) >>= readArray v_y_values)) (((readArray scratch 11) >>= readArray v_y_values)))) (liftA2 (*) (liftA2 (-) (((readArray scratch 12) >>= readArray v_y_values)) (((readArray scratch 11) >>= readArray v_y_values))) (liftA2 (-) (((readArray scratch 9) >>= readArray v_x_values)) (((readArray scratch 11) >>= readArray v_x_values))))) >>= writeArray scratch 13
                ifIO (liftA2 (<=) (readArray scratch 13) (pure (0 :: Int))) (do
                  liftIO $ (liftA2 (-) (readArray scratch 5) (pure (1 :: Int))) >>= writeArray scratch 5
                  pure ()) (do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
                  pure ())
                pure ()
              liftIO $ liftA2 (,) (readArray scratch 5) (readArray scratch 9) >>= uncurry (writeArray v_hull_stack)
              liftIO $ (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) >>= writeArray scratch 5
              liftIO $ (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) >>= writeArray scratch 7
              pure ()
            liftIO $ (liftA2 (-) (readArray scratch 5) (pure (1 :: Int))) >>= writeArray scratch 5
            liftIO $ (liftA2 (+) (readArray scratch 6) (pure (1 :: Int))) >>= writeArray scratch 6
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 14
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 15
          whileIO (liftA2 (<) (readArray scratch 14) (readArray scratch 5)) $ do
            liftIO $ (((readArray scratch 14) >>= readArray v_hull_stack)) >>= writeArray scratch 16
            liftIO $ (((liftA2 rem (liftA2 (+) (readArray scratch 14) (pure (1 :: Int))) (readArray scratch 5)) >>= readArray v_hull_stack)) >>= writeArray scratch 17
            liftIO $ (liftA2 (-) (liftA2 (+) (readArray scratch 15) (liftA2 (*) (((readArray scratch 16) >>= readArray v_x_values)) (((readArray scratch 17) >>= readArray v_y_values)))) (liftA2 (*) (((readArray scratch 16) >>= readArray v_y_values)) (((readArray scratch 17) >>= readArray v_x_values)))) >>= writeArray scratch 15
            liftIO $ (liftA2 (+) (readArray scratch 14) (pure (1 :: Int))) >>= writeArray scratch 14
            pure ()
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 5) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 15) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
