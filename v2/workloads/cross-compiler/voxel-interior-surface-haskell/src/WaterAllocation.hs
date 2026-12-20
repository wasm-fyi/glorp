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
  v_voxels <- newArray (0, 13823) 0 :: IO (IOUArray Int Int)
  v_accessible <- newArray (0, 13823) 0 :: IO (IOUArray Int Int)
  v_queue <- newArray (0, 13823) 0 :: IO (IOUArray Int Int)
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
          whileIO (liftA2 (<) (readArray scratch 2) (pure (13824 :: Int))) $ do
            liftIO $ (liftA2 rem (readArray scratch 2) (pure (24 :: Int))) >>= writeArray scratch 3
            liftIO $ (liftA2 rem (liftA2 quot (readArray scratch 2) (pure (24 :: Int))) (pure (24 :: Int))) >>= writeArray scratch 4
            liftIO $ (liftA2 quot (readArray scratch 2) (pure (576 :: Int))) >>= writeArray scratch 5
            liftIO $ (liftA2 (-) (readArray scratch 3) (pure (11 :: Int))) >>= writeArray scratch 6
            liftIO $ (liftA2 (-) (readArray scratch 4) (pure (11 :: Int))) >>= writeArray scratch 7
            liftIO $ (liftA2 (-) (readArray scratch 5) (pure (11 :: Int))) >>= writeArray scratch 8
            liftIO $ (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 6) (readArray scratch 6)) (liftA2 (*) (readArray scratch 7) (readArray scratch 7))) (liftA2 (*) (readArray scratch 8) (readArray scratch 8))) >>= writeArray scratch 9
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
            ifIO (((liftA2 (>=) (readArray scratch 9) (liftA2 (+) (pure (31 :: Int)) (liftA2 rem (readArray scratch 1) (pure (11 :: Int))))) >>= \pass -> if pass then (liftA2 (<) (readArray scratch 9) (liftA2 (+) (pure (88 :: Int)) (liftA2 rem (readArray scratch 1) (pure (21 :: Int))))) else pure False)) (do
              liftIO $ (pure (1 :: Int)) >>= writeArray scratch 10
              pure ()) (do
              pure ())
            ifIO (((liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 4) (pure (19 :: Int)))) (liftA2 (*) (readArray scratch 5) (pure (37 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (pure (97 :: Int))) (pure (5 :: Int))) >>= \pass -> if pass then (liftA2 (<) (readArray scratch 9) (pure (133 :: Int))) else pure False)) (do
              liftIO $ (pure (1 :: Int)) >>= writeArray scratch 10
              pure ()) (do
              pure ())
            ifIO (((liftA2 (==) (liftA2 rem (liftA2 (+) (readArray scratch 3) (readArray scratch 1)) (pure (7 :: Int))) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (==) (liftA2 rem (liftA2 (+) (readArray scratch 4) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 1))) (pure (5 :: Int))) (pure (0 :: Int))) else pure False)) (do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
              pure ()) (do
              pure ())
            liftIO $ liftA2 (,) (readArray scratch 2) (readArray scratch 10) >>= uncurry (writeArray v_voxels)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_accessible)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 12
          liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (1 :: Int)) >>= uncurry (writeArray v_accessible)
          liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray v_queue)
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
          whileIO (liftA2 (<) (readArray scratch 11) (readArray scratch 12)) $ do
            liftIO $ (((readArray scratch 11) >>= readArray v_queue)) >>= writeArray scratch 2
            liftIO $ (liftA2 rem (readArray scratch 2) (pure (24 :: Int))) >>= writeArray scratch 14
            liftIO $ (liftA2 rem (liftA2 quot (readArray scratch 2) (pure (24 :: Int))) (pure (24 :: Int))) >>= writeArray scratch 15
            liftIO $ (liftA2 quot (readArray scratch 2) (pure (576 :: Int))) >>= writeArray scratch 16
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 17
            whileIO (liftA2 (<) (readArray scratch 17) (pure (6 :: Int))) $ do
              liftIO $ (readArray scratch 2) >>= writeArray scratch 18
              ifIO (((liftA2 (==) (readArray scratch 17) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>) (readArray scratch 14) (pure (0 :: Int))) else pure False)) (do
                liftIO $ (liftA2 (-) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 18
                pure ()) (do
                ifIO (((liftA2 (==) (readArray scratch 17) (pure (1 :: Int))) >>= \pass -> if pass then (liftA2 (<) (readArray scratch 14) (pure (23 :: Int))) else pure False)) (do
                  liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 18
                  pure ()) (do
                  ifIO (((liftA2 (==) (readArray scratch 17) (pure (2 :: Int))) >>= \pass -> if pass then (liftA2 (>) (readArray scratch 15) (pure (0 :: Int))) else pure False)) (do
                    liftIO $ (liftA2 (-) (readArray scratch 2) (pure (24 :: Int))) >>= writeArray scratch 18
                    pure ()) (do
                    ifIO (((liftA2 (==) (readArray scratch 17) (pure (3 :: Int))) >>= \pass -> if pass then (liftA2 (<) (readArray scratch 15) (pure (23 :: Int))) else pure False)) (do
                      liftIO $ (liftA2 (+) (readArray scratch 2) (pure (24 :: Int))) >>= writeArray scratch 18
                      pure ()) (do
                      ifIO (((liftA2 (==) (readArray scratch 17) (pure (4 :: Int))) >>= \pass -> if pass then (liftA2 (>) (readArray scratch 16) (pure (0 :: Int))) else pure False)) (do
                        liftIO $ (liftA2 (-) (readArray scratch 2) (pure (576 :: Int))) >>= writeArray scratch 18
                        pure ()) (do
                        ifIO (((liftA2 (==) (readArray scratch 17) (pure (5 :: Int))) >>= \pass -> if pass then (liftA2 (<) (readArray scratch 16) (pure (23 :: Int))) else pure False)) (do
                          liftIO $ (liftA2 (+) (readArray scratch 2) (pure (576 :: Int))) >>= writeArray scratch 18
                          pure ()) (do
                          pure ())
                        pure ())
                      pure ())
                    pure ())
                  pure ())
                pure ())
              ifIO (liftA2 (==) (((readArray scratch 18) >>= readArray v_voxels)) (pure (1 :: Int))) (do
                liftIO $ (liftA2 (+) (readArray scratch 13) (pure (1 :: Int))) >>= writeArray scratch 13
                pure ()) (do
                ifIO (liftA2 (==) (((readArray scratch 18) >>= readArray v_accessible)) (pure (0 :: Int))) (do
                  liftIO $ liftA2 (,) (readArray scratch 18) (pure (1 :: Int)) >>= uncurry (writeArray v_accessible)
                  liftIO $ liftA2 (,) (readArray scratch 12) (readArray scratch 18) >>= uncurry (writeArray v_queue)
                  liftIO $ (liftA2 (+) (readArray scratch 12) (pure (1 :: Int))) >>= writeArray scratch 12
                  pure ()) (do
                  pure ())
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 17) (pure (1 :: Int))) >>= writeArray scratch 17
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 11) (pure (1 :: Int))) >>= writeArray scratch 11
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 19
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (13824 :: Int))) $ do
            ifIO (((liftA2 (==) (((readArray scratch 2) >>= readArray v_voxels)) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (==) (((readArray scratch 2) >>= readArray v_accessible)) (pure (0 :: Int))) else pure False)) (do
              liftIO $ (liftA2 (+) (readArray scratch 19) (pure (1 :: Int))) >>= writeArray scratch 19
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 13) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 12) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 19) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
