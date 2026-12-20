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
  scratch <- newArray (0, 15) 0 :: IO (IOUArray Int Int)
  v_residual <- newArray (0, 2303) 0 :: IO (IOUArray Int Int)
  v_queue <- newArray (0, 47) 0 :: IO (IOUArray Int Int)
  v_parent_node <- newArray (0, 47) 0 :: IO (IOUArray Int Int)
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
        whileIO (liftA2 (<) (readArray scratch 1) (pure (25 :: Int))) $ do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (2304 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_residual)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (47 :: Int))) $ do
            ifIO (liftA2 (<) (readArray scratch 3) (pure (13 :: Int))) (do
              liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 (+) (pure (6 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (19 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (23 :: Int)))) (pure (37 :: Int)))) >>= uncurry (writeArray v_residual)
              pure ()) (do
              pure ())
            ifIO (liftA2 (>) (readArray scratch 3) (pure (34 :: Int))) (do
              liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (48 :: Int))) (pure (47 :: Int))) (liftA2 (+) (pure (9 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (43 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (11 :: Int)))) (pure (29 :: Int)))) >>= uncurry (writeArray v_residual)
              pure ()) (do
              pure ())
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 4
            whileIO (liftA2 (<) (readArray scratch 4) (pure (47 :: Int))) $ do
              ifIO (((liftA2 (<) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 4) (pure (19 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (11 :: Int)))) (pure (83 :: Int))) (pure (11 :: Int))) >>= \pass -> if pass then pure True else (liftA2 (==) (readArray scratch 4) (liftA2 (+) (readArray scratch 3) (pure (1 :: Int)))))) (do
                liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (48 :: Int))) (readArray scratch 4)) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 4) (pure (29 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (37 :: Int)))) (pure (24 :: Int)))) >>= uncurry (writeArray v_residual)
                pure ()) (do
                pure ())
              liftIO $ (liftA2 (+) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 4
              pure ()
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
          liftIO $ (pure (1 :: Int)) >>= writeArray scratch 6
          whileIO (liftA2 (>) (readArray scratch 6) (pure (0 :: Int))) $ do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
            whileIO (liftA2 (<) (readArray scratch 2) (pure (48 :: Int))) $ do
              liftIO $ liftA2 (,) (readArray scratch 2) (fmap negate (pure (1 :: Int))) >>= uncurry (writeArray v_parent_node)
              liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
              pure ()
            liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray v_parent_node)
            liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray v_queue)
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
            liftIO $ (pure (1 :: Int)) >>= writeArray scratch 8
            whileIO (((liftA2 (<) (readArray scratch 7) (readArray scratch 8)) >>= \pass -> if pass then (liftA2 (<) (((pure (47 :: Int)) >>= readArray v_parent_node)) (pure (0 :: Int))) else pure False)) $ do
              liftIO $ (((readArray scratch 7) >>= readArray v_queue)) >>= writeArray scratch 3
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
              whileIO (liftA2 (<) (readArray scratch 9) (pure (48 :: Int))) $ do
                ifIO (((liftA2 (<) (((readArray scratch 9) >>= readArray v_parent_node)) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>) (((liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (48 :: Int))) (readArray scratch 9)) >>= readArray v_residual)) (pure (0 :: Int))) else pure False)) (do
                  liftIO $ liftA2 (,) (readArray scratch 9) (readArray scratch 3) >>= uncurry (writeArray v_parent_node)
                  liftIO $ liftA2 (,) (readArray scratch 8) (readArray scratch 9) >>= uncurry (writeArray v_queue)
                  liftIO $ (liftA2 (+) (readArray scratch 8) (pure (1 :: Int))) >>= writeArray scratch 8
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 (+) (readArray scratch 9) (pure (1 :: Int))) >>= writeArray scratch 9
                pure ()
              liftIO $ (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) >>= writeArray scratch 7
              pure ()
            ifIO (liftA2 (<) (((pure (47 :: Int)) >>= readArray v_parent_node)) (pure (0 :: Int))) (do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
              pure ()) (do
              liftIO $ (pure (1000 :: Int)) >>= writeArray scratch 10
              liftIO $ (pure (47 :: Int)) >>= writeArray scratch 3
              whileIO (liftA2 (>) (readArray scratch 3) (pure (0 :: Int))) $ do
                liftIO $ (((readArray scratch 3) >>= readArray v_parent_node)) >>= writeArray scratch 11
                liftIO $ (((liftA2 (+) (liftA2 (*) (readArray scratch 11) (pure (48 :: Int))) (readArray scratch 3)) >>= readArray v_residual)) >>= writeArray scratch 12
                ifIO (liftA2 (<) (readArray scratch 12) (readArray scratch 10)) (do
                  liftIO $ (readArray scratch 12) >>= writeArray scratch 10
                  pure ()) (do
                  pure ())
                liftIO $ (readArray scratch 11) >>= writeArray scratch 3
                pure ()
              liftIO $ (pure (47 :: Int)) >>= writeArray scratch 3
              whileIO (liftA2 (>) (readArray scratch 3) (pure (0 :: Int))) $ do
                liftIO $ (((readArray scratch 3) >>= readArray v_parent_node)) >>= writeArray scratch 13
                liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 13) (pure (48 :: Int))) (readArray scratch 3)) >>= writeArray scratch 14
                liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (48 :: Int))) (readArray scratch 13)) >>= writeArray scratch 15
                liftIO $ liftA2 (,) (readArray scratch 14) (liftA2 (-) (((readArray scratch 14) >>= readArray v_residual)) (readArray scratch 10)) >>= uncurry (writeArray v_residual)
                liftIO $ liftA2 (,) (readArray scratch 15) (liftA2 (+) (((readArray scratch 15) >>= readArray v_residual)) (readArray scratch 10)) >>= uncurry (writeArray v_residual)
                liftIO $ (readArray scratch 13) >>= writeArray scratch 3
                pure ()
              liftIO $ (liftA2 (+) (readArray scratch 5) (readArray scratch 10)) >>= writeArray scratch 5
              pure ())
            pure ()
          liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 5) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
