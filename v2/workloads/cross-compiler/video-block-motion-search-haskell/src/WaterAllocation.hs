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
  scratch <- newArray (0, 22) 0 :: IO (IOUArray Int Int)
  v_first_frame <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  v_second_frame <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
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
          whileIO (liftA2 (<) (readArray scratch 2) (pure (3072 :: Int))) $ do
            liftIO $ (liftA2 quot (readArray scratch 2) (pure (64 :: Int))) >>= writeArray scratch 3
            liftIO $ (liftA2 rem (readArray scratch 2) (pure (64 :: Int))) >>= writeArray scratch 4
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (97 :: Int))) (liftA2 (*) (readArray scratch 3) (pure (131 :: Int)))) (liftA2 (*) (liftA2 (*) (liftA2 quot (readArray scratch 4) (pure (9 :: Int))) (liftA2 quot (readArray scratch 3) (pure (7 :: Int)))) (pure (43 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (19 :: Int)))) (pure (256 :: Int))) >>= uncurry (writeArray v_first_frame)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (3072 :: Int))) $ do
            liftIO $ (liftA2 quot (readArray scratch 2) (pure (64 :: Int))) >>= writeArray scratch 5
            liftIO $ (liftA2 rem (readArray scratch 2) (pure (64 :: Int))) >>= writeArray scratch 6
            liftIO $ (liftA2 rem (liftA2 (-) (liftA2 (-) (liftA2 (+) (liftA2 (+) (readArray scratch 6) (pure (64 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 6) (pure (21 :: Int))) (pure (2 :: Int)))) (liftA2 rem (readArray scratch 1) (pure (5 :: Int)))) (pure (1 :: Int))) (pure (64 :: Int))) >>= writeArray scratch 7
            liftIO $ (liftA2 rem (liftA2 (-) (liftA2 (-) (liftA2 (+) (liftA2 (+) (readArray scratch 5) (pure (48 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 5) (pure (17 :: Int))) (pure (3 :: Int)))) (liftA2 rem (readArray scratch 1) (pure (7 :: Int)))) (pure (1 :: Int))) (pure (48 :: Int))) >>= writeArray scratch 8
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 rem (liftA2 (+) (((liftA2 (+) (liftA2 (*) (readArray scratch 8) (pure (64 :: Int))) (readArray scratch 7)) >>= readArray v_first_frame)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (17 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (19 :: Int)))) (pure (7 :: Int)))) (pure (256 :: Int))) >>= uncurry (writeArray v_second_frame)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (4 :: Int)) >>= writeArray scratch 9
          whileIO (liftA2 (<) (readArray scratch 9) (pure (36 :: Int))) $ do
            liftIO $ (pure (4 :: Int)) >>= writeArray scratch 10
            whileIO (liftA2 (<) (readArray scratch 10) (pure (52 :: Int))) $ do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
              liftIO $ (pure (100000 :: Int)) >>= writeArray scratch 12
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
              whileIO (liftA2 (<) (readArray scratch 11) (pure (9 :: Int))) $ do
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 14
                whileIO (liftA2 (<) (readArray scratch 14) (pure (9 :: Int))) $ do
                  liftIO $ (liftA2 (-) (liftA2 (+) (readArray scratch 10) (readArray scratch 14)) (pure (4 :: Int))) >>= writeArray scratch 15
                  liftIO $ (liftA2 (-) (liftA2 (+) (readArray scratch 9) (readArray scratch 11)) (pure (4 :: Int))) >>= writeArray scratch 16
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 17
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 18
                  whileIO (liftA2 (<) (readArray scratch 18) (pure (8 :: Int))) $ do
                    liftIO $ (pure (0 :: Int)) >>= writeArray scratch 19
                    whileIO (liftA2 (<) (readArray scratch 19) (pure (8 :: Int))) $ do
                      liftIO $ (liftA2 (-) (((liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 (+) (readArray scratch 16) (readArray scratch 18)) (pure (64 :: Int))) (readArray scratch 15)) (readArray scratch 19)) >>= readArray v_first_frame)) (((liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 (+) (readArray scratch 9) (readArray scratch 18)) (pure (64 :: Int))) (readArray scratch 10)) (readArray scratch 19)) >>= readArray v_second_frame))) >>= writeArray scratch 20
                      ifIO (liftA2 (<) (readArray scratch 20) (pure (0 :: Int))) (do
                        liftIO $ (liftA2 (-) (pure (0 :: Int)) (readArray scratch 20)) >>= writeArray scratch 20
                        pure ()) (do
                        pure ())
                      liftIO $ (liftA2 (+) (readArray scratch 17) (readArray scratch 20)) >>= writeArray scratch 17
                      liftIO $ (liftA2 (+) (readArray scratch 19) (pure (1 :: Int))) >>= writeArray scratch 19
                      pure ()
                    liftIO $ (liftA2 (+) (readArray scratch 18) (pure (1 :: Int))) >>= writeArray scratch 18
                    pure ()
                  liftIO $ (liftA2 (-) (readArray scratch 14) (pure (4 :: Int))) >>= writeArray scratch 21
                  liftIO $ (liftA2 (-) (readArray scratch 11) (pure (4 :: Int))) >>= writeArray scratch 22
                  liftIO $ (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 17) (pure (17 :: Int))) (liftA2 (*) (readArray scratch 21) (readArray scratch 21))) (liftA2 (*) (readArray scratch 22) (readArray scratch 22))) >>= writeArray scratch 17
                  ifIO (liftA2 (<) (readArray scratch 17) (readArray scratch 12)) (do
                    liftIO $ (readArray scratch 17) >>= writeArray scratch 12
                    liftIO $ (liftA2 (+) (liftA2 (*) (pure (9 :: Int)) (readArray scratch 11)) (readArray scratch 14)) >>= writeArray scratch 13
                    pure ()) (do
                    pure ())
                  liftIO $ (liftA2 (+) (readArray scratch 14) (pure (1 :: Int))) >>= writeArray scratch 14
                  pure ()
                liftIO $ (liftA2 (+) (readArray scratch 11) (pure (1 :: Int))) >>= writeArray scratch 11
                pure ()
              liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 13) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
              liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 12) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
              liftIO $ (liftA2 (+) (readArray scratch 10) (pure (8 :: Int))) >>= writeArray scratch 10
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 9) (pure (8 :: Int))) >>= writeArray scratch 9
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
