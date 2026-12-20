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
  v_bucket_head <- newArray (0, 95) 0 :: IO (IOUArray Int Int)
  v_chain_next <- newArray (0, 5119) 0 :: IO (IOUArray Int Int)
  v_extent_start <- newArray (0, 5119) 0 :: IO (IOUArray Int Int)
  v_extent_blocks <- newArray (0, 5119) 0 :: IO (IOUArray Int Int)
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
          whileIO (liftA2 (<) (readArray scratch 2) (pure (96 :: Int))) $ do
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray v_bucket_head)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (<) (readArray scratch 3) (pure (5120 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (17 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (73 :: Int))) (pure (29 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (pure (96 :: Int))) >>= writeArray scratch 2
            liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (31 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (5 :: Int))) (pure (17 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (47 :: Int)))) (pure (8200 :: Int))) >>= uncurry (writeArray v_extent_start)
            liftIO $ liftA2 (,) (readArray scratch 3) (liftA2 (+) (pure (1 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (11 :: Int)))) (pure (192 :: Int)))) >>= uncurry (writeArray v_extent_blocks)
            liftIO $ liftA2 (,) (readArray scratch 3) (((readArray scratch 2) >>= readArray v_bucket_head)) >>= uncurry (writeArray v_chain_next)
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= uncurry (writeArray v_bucket_head)
            liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 3
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (96 :: Int))) $ do
            liftIO $ (((readArray scratch 2) >>= readArray v_bucket_head)) >>= writeArray scratch 4
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
            whileIO (liftA2 (>) (readArray scratch 4) (pure (0 :: Int))) $ do
              liftIO $ (liftA2 (-) (readArray scratch 4) (pure (1 :: Int))) >>= writeArray scratch 3
              liftIO $ (((readArray scratch 3) >>= readArray v_chain_next)) >>= writeArray scratch 4
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
              liftIO $ (readArray scratch 5) >>= writeArray scratch 7
              liftIO $ (pure (1 :: Int)) >>= writeArray scratch 8
              whileIO (((liftA2 (>) (readArray scratch 7) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (>) (readArray scratch 8) (pure (0 :: Int))) else pure False)) $ do
                ifIO (liftA2 (>) (((liftA2 (-) (readArray scratch 7) (pure (1 :: Int))) >>= readArray v_extent_start)) (((readArray scratch 3) >>= readArray v_extent_start))) (do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
                  pure ()) (do
                  liftIO $ (readArray scratch 7) >>= writeArray scratch 6
                  liftIO $ (((liftA2 (-) (readArray scratch 7) (pure (1 :: Int))) >>= readArray v_chain_next)) >>= writeArray scratch 7
                  pure ())
                pure ()
              liftIO $ liftA2 (,) (readArray scratch 3) (readArray scratch 7) >>= uncurry (writeArray v_chain_next)
              ifIO (liftA2 (==) (readArray scratch 6) (pure (0 :: Int))) (do
                liftIO $ (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= writeArray scratch 5
                pure ()) (do
                liftIO $ liftA2 (,) (liftA2 (-) (readArray scratch 6) (pure (1 :: Int))) (liftA2 (+) (readArray scratch 3) (pure (1 :: Int))) >>= uncurry (writeArray v_chain_next)
                pure ())
              pure ()
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
            liftIO $ (readArray scratch 5) >>= writeArray scratch 14
            whileIO (liftA2 (>) (readArray scratch 14) (pure (0 :: Int))) $ do
              liftIO $ (((liftA2 (-) (readArray scratch 14) (pure (1 :: Int))) >>= readArray v_extent_start)) >>= writeArray scratch 15
              liftIO $ (liftA2 (+) (readArray scratch 15) (((liftA2 (-) (readArray scratch 14) (pure (1 :: Int))) >>= readArray v_extent_blocks))) >>= writeArray scratch 16
              ifIO (((liftA2 (==) (readArray scratch 11) (pure (0 :: Int))) >>= \pass -> if pass then pure True else (((liftA2 (>) (readArray scratch 15) (liftA2 (+) (readArray scratch 13) (pure (31 :: Int)))) >>= \pass -> if pass then pure True else (liftA2 (>) (liftA2 (-) (readArray scratch 16) (readArray scratch 12)) (pure (528 :: Int))))))) (do
                ifIO (liftA2 (>) (readArray scratch 11) (pure (0 :: Int))) (do
                  liftIO $ (liftA2 (-) (liftA2 (+) (readArray scratch 10) (readArray scratch 13)) (readArray scratch 12)) >>= writeArray scratch 10
                  pure ()) (do
                  pure ())
                ifIO (liftA2 (>) (readArray scratch 15) (readArray scratch 13)) (do
                  liftIO $ (liftA2 (-) (liftA2 (+) (readArray scratch 9) (readArray scratch 15)) (readArray scratch 13)) >>= writeArray scratch 9
                  pure ()) (do
                  pure ())
                liftIO $ (readArray scratch 15) >>= writeArray scratch 12
                liftIO $ (readArray scratch 16) >>= writeArray scratch 13
                liftIO $ (liftA2 (+) (readArray scratch 11) (pure (1 :: Int))) >>= writeArray scratch 11
                pure ()) (do
                ifIO (liftA2 (>) (readArray scratch 16) (readArray scratch 13)) (do
                  liftIO $ (readArray scratch 16) >>= writeArray scratch 13
                  pure ()) (do
                  pure ())
                pure ())
              liftIO $ (((liftA2 (-) (readArray scratch 14) (pure (1 :: Int))) >>= readArray v_chain_next)) >>= writeArray scratch 14
              pure ()
            ifIO (liftA2 (>) (readArray scratch 11) (pure (0 :: Int))) (do
              liftIO $ (liftA2 (-) (liftA2 (+) (readArray scratch 10) (readArray scratch 13)) (readArray scratch 12)) >>= writeArray scratch 10
              pure ()) (do
              pure ())
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 9) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 10) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 11) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
