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
  scratch <- newArray (0, 14) 0 :: IO (IOUArray Int Int)
  v_coordinates_y <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  v_selected <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  v_stack_left <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
  v_stack_right <- newArray (0, 511) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (42 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (512 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (*) (readArray scratch 2) (liftA2 (+) (pure (3 :: Int)) (liftA2 rem (readArray scratch 1) (pure (5 :: Int))))) (pure (190 :: Int))) >>= writeArray scratch 3
            ifIO (liftA2 (>=) (readArray scratch 3) (pure (95 :: Int))) (do
              liftIO $ (liftA2 (-) (pure (190 :: Int)) (readArray scratch 3)) >>= writeArray scratch 3
              pure ()) (do
              pure ())
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (liftA2 (+) (pure (2 :: Int)) (liftA2 rem (liftA2 quot (readArray scratch 2) (pure (113 :: Int))) (pure (3 :: Int))))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (19 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (23 :: Int)))) (pure (27 :: Int)))) >>= uncurry (writeArray v_coordinates_y)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_selected)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (1 :: Int)) >>= uncurry (writeArray v_selected)
          liftIO $ liftA2 (,) (pure (511 :: Int)) (pure (1 :: Int)) >>= uncurry (writeArray v_selected)
          liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray v_stack_left)
          liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (511 :: Int)) >>= uncurry (writeArray v_stack_right)
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 4
          liftIO $ (liftA2 (+) (pure (4 :: Int)) (liftA2 rem (readArray scratch 1) (pure (14 :: Int)))) >>= writeArray scratch 5
          whileIO (liftA2 (>) (readArray scratch 4) (pure (0 :: Int))) $ do
            liftIO $ (liftA2 (-) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
            liftIO $ (((readArray scratch 4) >>= readArray v_stack_left)) >>= writeArray scratch 6
            liftIO $ (((readArray scratch 4) >>= readArray v_stack_right)) >>= writeArray scratch 7
            liftIO $ (liftA2 (-) (((readArray scratch 7) >>= readArray v_coordinates_y)) (((readArray scratch 6) >>= readArray v_coordinates_y))) >>= writeArray scratch 8
            liftIO $ (liftA2 (-) (readArray scratch 7) (readArray scratch 6)) >>= writeArray scratch 9
            liftIO $ (liftA2 (+) (readArray scratch 9) (readArray scratch 8)) >>= writeArray scratch 10
            ifIO (liftA2 (<) (readArray scratch 8) (pure (0 :: Int))) (do
              liftIO $ (liftA2 (-) (readArray scratch 9) (readArray scratch 8)) >>= writeArray scratch 10
              pure ()) (do
              pure ())
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
            liftIO $ (liftA2 (*) (readArray scratch 10) (readArray scratch 5)) >>= writeArray scratch 12
            liftIO $ (liftA2 (+) (readArray scratch 6) (pure (1 :: Int))) >>= writeArray scratch 2
            whileIO (liftA2 (<) (readArray scratch 2) (readArray scratch 7)) $ do
              liftIO $ (liftA2 (-) (((readArray scratch 2) >>= readArray v_coordinates_y)) (((readArray scratch 6) >>= readArray v_coordinates_y))) >>= writeArray scratch 13
              liftIO $ (liftA2 (-) (liftA2 (*) (readArray scratch 13) (readArray scratch 9)) (liftA2 (*) (liftA2 (-) (readArray scratch 2) (readArray scratch 6)) (readArray scratch 8))) >>= writeArray scratch 14
              ifIO (liftA2 (<) (readArray scratch 14) (pure (0 :: Int))) (do
                liftIO $ (liftA2 (-) (pure (0 :: Int)) (readArray scratch 14)) >>= writeArray scratch 14
                pure ()) (do
                pure ())
              ifIO (liftA2 (>) (readArray scratch 14) (readArray scratch 12)) (do
                liftIO $ (readArray scratch 14) >>= writeArray scratch 12
                liftIO $ (readArray scratch 2) >>= writeArray scratch 11
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
              pure ()
            ifIO (liftA2 (>) (readArray scratch 11) (pure (0 :: Int))) (do
              liftIO $ liftA2 (,) (readArray scratch 11) (pure (1 :: Int)) >>= uncurry (writeArray v_selected)
              liftIO $ liftA2 (,) (readArray scratch 4) (readArray scratch 6) >>= uncurry (writeArray v_stack_left)
              liftIO $ liftA2 (,) (readArray scratch 4) (readArray scratch 11) >>= uncurry (writeArray v_stack_right)
              liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) (readArray scratch 11) >>= uncurry (writeArray v_stack_left)
              liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) (readArray scratch 7) >>= uncurry (writeArray v_stack_right)
              liftIO $ (liftA2 (+) (readArray scratch 4) (pure (2 :: Int))) >>= writeArray scratch 4
              pure ()) (do
              pure ())
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (512 :: Int))) $ do
            ifIO (liftA2 (==) (((readArray scratch 2) >>= readArray v_selected)) (pure (1 :: Int))) (do
              liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 2) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
              liftIO $ (((readArray scratch 0) >>= \arg_0 -> (((readArray scratch 2) >>= readArray v_coordinates_y)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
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
