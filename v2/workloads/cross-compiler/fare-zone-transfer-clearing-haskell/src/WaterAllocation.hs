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
  v_last_time <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  v_last_zone <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  v_paid_today <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  v_day_of_card <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  v_operator_money <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (20 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (1536 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (fmap negate (pure (1 :: Int))) >>= uncurry (writeArray v_day_of_card)
            liftIO $ liftA2 (,) (readArray scratch 2) (fmap negate (pure (720 :: Int))) >>= uncurry (writeArray v_last_time)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_last_zone)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_paid_today)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (21 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
            whileIO (liftA2 (<) (readArray scratch 4) (pure (12 :: Int))) $ do
              liftIO $ liftA2 (,) (readArray scratch 4) (pure (0 :: Int)) >>= uncurry (writeArray v_operator_money)
              liftIO $ (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
              pure ()
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
            whileIO (liftA2 (<) (readArray scratch 5) (pure (6144 :: Int))) $ do
              liftIO $ (liftA2 quot (liftA2 (*) (readArray scratch 5) (pure (15 :: Int))) (pure (64 :: Int))) >>= writeArray scratch 7
              liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (1440 :: Int))) (readArray scratch 7)) >>= writeArray scratch 8
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 1) (pure (29 :: Int))) (liftA2 (*) (readArray scratch 3) (pure (7 :: Int)))) (liftA2 quot (readArray scratch 5) (pure (96 :: Int)))) (pure (37 :: Int))) >>= writeArray scratch 9
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 5) (pure (109 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 5) (pure (13 :: Int))) (pure (37 :: Int)))) (liftA2 (*) (readArray scratch 9) (pure (41 :: Int)))) (pure (1536 :: Int))) >>= writeArray scratch 2
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (19 :: Int))) (liftA2 quot (readArray scratch 5) (pure (7 :: Int)))) (readArray scratch 1)) (pure (12 :: Int))) >>= writeArray scratch 4
              liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 quot (readArray scratch 5) (pure (17 :: Int))) (liftA2 (*) (readArray scratch 4) (pure (3 :: Int)))) (liftA2 (*) (readArray scratch 3) (pure (5 :: Int)))) (pure (8 :: Int))) >>= writeArray scratch 10
              liftIO $ (liftA2 (+) (liftA2 (+) (pure (140 :: Int)) (liftA2 (*) (pure (53 :: Int)) (readArray scratch 10))) (liftA2 (*) (pure (7 :: Int)) (liftA2 rem (readArray scratch 4) (pure (3 :: Int))))) >>= writeArray scratch 11
              liftIO $ (liftA2 (+) (pure (850 :: Int)) (liftA2 (*) (pure (45 :: Int)) (liftA2 rem (readArray scratch 2) (pure (5 :: Int))))) >>= writeArray scratch 12
              ifIO (liftA2 (<) (liftA2 rem (readArray scratch 2) (pure (11 :: Int))) (pure (4 :: Int))) (do
                liftIO $ (liftA2 quot (liftA2 (*) (readArray scratch 11) (pure (2 :: Int))) (pure (3 :: Int))) >>= writeArray scratch 11
                liftIO $ (liftA2 quot (liftA2 (*) (readArray scratch 12) (pure (2 :: Int))) (pure (3 :: Int))) >>= writeArray scratch 12
                pure ()) (do
                pure ())
              ifIO (liftA2 (/=) (((readArray scratch 2) >>= readArray v_day_of_card)) (readArray scratch 3)) (do
                liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 3) >>= uncurry (writeArray v_day_of_card)
                liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_paid_today)
                pure ()) (do
                pure ())
              liftIO $ (readArray scratch 11) >>= writeArray scratch 13
              ifIO (liftA2 (<=) (liftA2 (-) (readArray scratch 8) (((readArray scratch 2) >>= readArray v_last_time))) (pure (87 :: Int))) (do
                liftIO $ (liftA2 (-) (readArray scratch 10) (((readArray scratch 2) >>= readArray v_last_zone))) >>= writeArray scratch 14
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
                ifIO (liftA2 (>) (readArray scratch 14) (pure (0 :: Int))) (do
                  liftIO $ (liftA2 (*) (pure (53 :: Int)) (readArray scratch 14)) >>= writeArray scratch 13
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (>) (readArray scratch 13) (readArray scratch 11)) (do
                  liftIO $ (readArray scratch 11) >>= writeArray scratch 13
                  pure ()) (do
                  pure ())
                pure ()) (do
                pure ())
              ifIO (liftA2 (>) (liftA2 (+) (((readArray scratch 2) >>= readArray v_paid_today)) (readArray scratch 13)) (readArray scratch 12)) (do
                liftIO $ (liftA2 (-) (readArray scratch 12) (((readArray scratch 2) >>= readArray v_paid_today))) >>= writeArray scratch 13
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (-) (liftA2 (+) (readArray scratch 6) (readArray scratch 11)) (readArray scratch 13)) >>= writeArray scratch 6
              liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 (+) (((readArray scratch 4) >>= readArray v_operator_money)) (readArray scratch 13)) >>= uncurry (writeArray v_operator_money)
              liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (((readArray scratch 2) >>= readArray v_paid_today)) (readArray scratch 13)) >>= uncurry (writeArray v_paid_today)
              liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 8) >>= uncurry (writeArray v_last_time)
              liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 10) >>= uncurry (writeArray v_last_zone)
              liftIO $ (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) >>= writeArray scratch 5
              pure ()
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 6) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
            whileIO (liftA2 (<) (readArray scratch 4) (pure (12 :: Int))) $ do
              liftIO $ (((readArray scratch 0) >>= \arg_0 -> (((readArray scratch 4) >>= readArray v_operator_money)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
              liftIO $ (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
