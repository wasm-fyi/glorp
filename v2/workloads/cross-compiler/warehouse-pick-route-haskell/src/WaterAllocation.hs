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
  scratch <- newArray (0, 26) 0 :: IO (IOUArray Int Int)
  v_coordinates_x <- newArray (0, 87) 0 :: IO (IOUArray Int Int)
  v_coordinates_y <- newArray (0, 87) 0 :: IO (IOUArray Int Int)
  v_distance_map <- newArray (0, 7743) 0 :: IO (IOUArray Int Int)
  v_order_ids <- newArray (0, 87) 0 :: IO (IOUArray Int Int)
  v_picked <- newArray (0, 87) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (18 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (88 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (31 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (9 :: Int))) (pure (71 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (17 :: Int)))) (pure (171 :: Int))) >>= uncurry (writeArray v_coordinates_x)
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (19 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (11 :: Int))) (pure (97 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (31 :: Int)))) (pure (147 :: Int))) >>= uncurry (writeArray v_coordinates_y)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_picked)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (88 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
            whileIO (liftA2 (<) (readArray scratch 3) (pure (88 :: Int))) $ do
              liftIO $ (liftA2 (-) (((readArray scratch 2) >>= readArray v_coordinates_x)) (((readArray scratch 3) >>= readArray v_coordinates_x))) >>= writeArray scratch 4
              liftIO $ (liftA2 (-) (((readArray scratch 2) >>= readArray v_coordinates_y)) (((readArray scratch 3) >>= readArray v_coordinates_y))) >>= writeArray scratch 5
              ifIO (liftA2 (<) (readArray scratch 4) (pure (0 :: Int))) (do
                liftIO $ (liftA2 (-) (pure (0 :: Int)) (readArray scratch 4)) >>= writeArray scratch 4
                pure ()) (do
                pure ())
              ifIO (liftA2 (<) (readArray scratch 5) (pure (0 :: Int))) (do
                liftIO $ (liftA2 (-) (pure (0 :: Int)) (readArray scratch 5)) >>= writeArray scratch 5
                pure ()) (do
                pure ())
              liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (88 :: Int))) (readArray scratch 3)) (liftA2 (+) (readArray scratch 4) (readArray scratch 5)) >>= uncurry (writeArray v_distance_map)
              liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
          liftIO $ liftA2 (,) (pure (0 :: Int)) (readArray scratch 6) >>= uncurry (writeArray v_order_ids)
          liftIO $ liftA2 (,) (readArray scratch 6) (pure (1 :: Int)) >>= uncurry (writeArray v_picked)
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 7
          whileIO (liftA2 (<) (readArray scratch 7) (pure (88 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
            liftIO $ (pure (1000 :: Int)) >>= writeArray scratch 9
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
            whileIO (liftA2 (<) (readArray scratch 2) (pure (88 :: Int))) $ do
              liftIO $ (((liftA2 (+) (liftA2 (*) (readArray scratch 6) (pure (88 :: Int))) (readArray scratch 2)) >>= readArray v_distance_map)) >>= writeArray scratch 10
              ifIO (((liftA2 (==) (((readArray scratch 2) >>= readArray v_picked)) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (<) (readArray scratch 10) (readArray scratch 9)) else pure False)) (do
                liftIO $ (readArray scratch 2) >>= writeArray scratch 8
                liftIO $ (readArray scratch 10) >>= writeArray scratch 9
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
              pure ()
            liftIO $ liftA2 (,) (readArray scratch 7) (readArray scratch 8) >>= uncurry (writeArray v_order_ids)
            liftIO $ liftA2 (,) (readArray scratch 8) (pure (1 :: Int)) >>= uncurry (writeArray v_picked)
            liftIO $ (readArray scratch 8) >>= writeArray scratch 6
            liftIO $ (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) >>= writeArray scratch 7
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 12
          whileIO (((liftA2 (<) (readArray scratch 11) (pure (64 :: Int))) >>= \pass -> if pass then (liftA2 (>) (readArray scratch 12) (pure (0 :: Int))) else pure False)) $ do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
            whileIO (((liftA2 (<) (readArray scratch 13) (pure (86 :: Int))) >>= \pass -> if pass then (liftA2 (==) (readArray scratch 12) (pure (0 :: Int))) else pure False)) $ do
              liftIO $ (((readArray scratch 13) >>= readArray v_order_ids)) >>= writeArray scratch 14
              liftIO $ (((liftA2 (+) (readArray scratch 13) (pure (1 :: Int))) >>= readArray v_order_ids)) >>= writeArray scratch 15
              liftIO $ (liftA2 (+) (readArray scratch 13) (pure (2 :: Int))) >>= writeArray scratch 16
              whileIO (((liftA2 (<) (readArray scratch 16) (pure (88 :: Int))) >>= \pass -> if pass then (liftA2 (==) (readArray scratch 12) (pure (0 :: Int))) else pure False)) $ do
                liftIO $ (((readArray scratch 16) >>= readArray v_order_ids)) >>= writeArray scratch 17
                liftIO $ (((liftA2 rem (liftA2 (+) (readArray scratch 16) (pure (1 :: Int))) (pure (88 :: Int))) >>= readArray v_order_ids)) >>= writeArray scratch 18
                liftIO $ (liftA2 (+) (((liftA2 (+) (liftA2 (*) (readArray scratch 14) (pure (88 :: Int))) (readArray scratch 15)) >>= readArray v_distance_map)) (((liftA2 (+) (liftA2 (*) (readArray scratch 17) (pure (88 :: Int))) (readArray scratch 18)) >>= readArray v_distance_map))) >>= writeArray scratch 19
                liftIO $ (liftA2 (+) (((liftA2 (+) (liftA2 (*) (readArray scratch 14) (pure (88 :: Int))) (readArray scratch 17)) >>= readArray v_distance_map)) (((liftA2 (+) (liftA2 (*) (readArray scratch 15) (pure (88 :: Int))) (readArray scratch 18)) >>= readArray v_distance_map))) >>= writeArray scratch 20
                ifIO (liftA2 (<) (readArray scratch 20) (readArray scratch 19)) (do
                  liftIO $ (liftA2 (+) (readArray scratch 13) (pure (1 :: Int))) >>= writeArray scratch 21
                  liftIO $ (readArray scratch 16) >>= writeArray scratch 22
                  whileIO (liftA2 (<) (readArray scratch 21) (readArray scratch 22)) $ do
                    liftIO $ (((readArray scratch 21) >>= readArray v_order_ids)) >>= writeArray scratch 23
                    liftIO $ liftA2 (,) (readArray scratch 21) (((readArray scratch 22) >>= readArray v_order_ids)) >>= uncurry (writeArray v_order_ids)
                    liftIO $ liftA2 (,) (readArray scratch 22) (readArray scratch 23) >>= uncurry (writeArray v_order_ids)
                    liftIO $ (liftA2 (+) (readArray scratch 21) (pure (1 :: Int))) >>= writeArray scratch 21
                    liftIO $ (liftA2 (-) (readArray scratch 22) (pure (1 :: Int))) >>= writeArray scratch 22
                    pure ()
                  liftIO $ (pure (1 :: Int)) >>= writeArray scratch 12
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 (+) (readArray scratch 16) (pure (1 :: Int))) >>= writeArray scratch 16
                pure ()
              liftIO $ (liftA2 (+) (readArray scratch 13) (pure (1 :: Int))) >>= writeArray scratch 13
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 11) (pure (1 :: Int))) >>= writeArray scratch 11
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 24
          whileIO (liftA2 (<) (readArray scratch 7) (pure (88 :: Int))) $ do
            liftIO $ (((readArray scratch 7) >>= readArray v_order_ids)) >>= writeArray scratch 25
            liftIO $ (((liftA2 rem (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) (pure (88 :: Int))) >>= readArray v_order_ids)) >>= writeArray scratch 26
            liftIO $ (liftA2 (+) (readArray scratch 24) (((liftA2 (+) (liftA2 (*) (readArray scratch 25) (pure (88 :: Int))) (readArray scratch 26)) >>= readArray v_distance_map))) >>= writeArray scratch 24
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 25) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) >>= writeArray scratch 7
            pure ()
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 24) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
