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
  scratch <- newArray (0, 25) 0 :: IO (IOUArray Int Int)
  v_texels <- newArray (0, 4095) 0 :: IO (IOUArray Int Int)
  v_mip_one <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  v_mip_two <- newArray (0, 255) 0 :: IO (IOUArray Int Int)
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
          whileIO (liftA2 (<) (readArray scratch 2) (pure (4096 :: Int))) $ do
            liftIO $ (liftA2 rem (readArray scratch 2) (pure (64 :: Int))) >>= writeArray scratch 3
            liftIO $ (liftA2 quot (readArray scratch 2) (pure (64 :: Int))) >>= writeArray scratch 4
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (73 :: Int))) (liftA2 (*) (readArray scratch 4) (pure (43 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (29 :: Int)))) (liftA2 (*) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (9 :: Int))) (liftA2 quot (readArray scratch 4) (pure (5 :: Int)))) (pure (67 :: Int)))) (pure (256 :: Int))) >>= uncurry (writeArray v_texels)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (1024 :: Int))) $ do
            liftIO $ (liftA2 (+) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (32 :: Int))) (pure (128 :: Int))) (liftA2 (*) (liftA2 rem (readArray scratch 2) (pure (32 :: Int))) (pure (2 :: Int)))) >>= writeArray scratch 5
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 quot (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (+) (((readArray scratch 5) >>= readArray v_texels)) (((liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) >>= readArray v_texels))) (((liftA2 (+) (readArray scratch 5) (pure (64 :: Int))) >>= readArray v_texels))) (((liftA2 (+) (readArray scratch 5) (pure (65 :: Int))) >>= readArray v_texels))) (pure (2 :: Int))) (pure (4 :: Int))) >>= uncurry (writeArray v_mip_one)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (<) (readArray scratch 2) (pure (256 :: Int))) $ do
            liftIO $ (liftA2 (+) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (16 :: Int))) (pure (64 :: Int))) (liftA2 (*) (liftA2 rem (readArray scratch 2) (pure (16 :: Int))) (pure (2 :: Int)))) >>= writeArray scratch 6
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 quot (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (+) (((readArray scratch 6) >>= readArray v_mip_one)) (((liftA2 (+) (readArray scratch 6) (pure (1 :: Int))) >>= readArray v_mip_one))) (((liftA2 (+) (readArray scratch 6) (pure (32 :: Int))) >>= readArray v_mip_one))) (((liftA2 (+) (readArray scratch 6) (pure (33 :: Int))) >>= readArray v_mip_one))) (pure (2 :: Int))) (pure (4 :: Int))) >>= uncurry (writeArray v_mip_two)
            liftIO $ (liftA2 (+) (readArray scratch 2) (pure (1 :: Int))) >>= writeArray scratch 2
            pure ()
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
          whileIO (liftA2 (<) (readArray scratch 7) (pure (8192 :: Int))) $ do
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 7) (liftA2 (+) (pure (97 :: Int)) (liftA2 rem (readArray scratch 1) (pure (11 :: Int))))) (liftA2 (*) (liftA2 quot (readArray scratch 7) (pure (37 :: Int))) (pure (71 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (19 :: Int)))) (pure (4096 :: Int))) >>= writeArray scratch 8
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 7) (liftA2 (+) (pure (59 :: Int)) (liftA2 rem (readArray scratch 1) (pure (17 :: Int))))) (liftA2 (*) (liftA2 quot (readArray scratch 7) (pure (23 :: Int))) (pure (131 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (37 :: Int)))) (pure (4096 :: Int))) >>= writeArray scratch 9
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 7) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 7) (pure (89 :: Int))) (pure (31 :: Int)))) (pure (3 :: Int))) >>= writeArray scratch 10
            liftIO $ (pure (64 :: Int)) >>= writeArray scratch 11
            ifIO (liftA2 (==) (readArray scratch 10) (pure (1 :: Int))) (do
              liftIO $ (pure (32 :: Int)) >>= writeArray scratch 11
              pure ()) (do
              ifIO (liftA2 (==) (readArray scratch 10) (pure (2 :: Int))) (do
                liftIO $ (pure (16 :: Int)) >>= writeArray scratch 11
                pure ()) (do
                pure ())
              pure ())
            liftIO $ (liftA2 quot (pure (64 :: Int)) (readArray scratch 11)) >>= writeArray scratch 12
            liftIO $ (liftA2 quot (readArray scratch 8) (readArray scratch 12)) >>= writeArray scratch 8
            liftIO $ (liftA2 quot (readArray scratch 9) (readArray scratch 12)) >>= writeArray scratch 9
            liftIO $ (liftA2 quot (readArray scratch 8) (pure (64 :: Int))) >>= writeArray scratch 13
            liftIO $ (liftA2 quot (readArray scratch 9) (pure (64 :: Int))) >>= writeArray scratch 14
            liftIO $ (liftA2 rem (readArray scratch 8) (pure (64 :: Int))) >>= writeArray scratch 15
            liftIO $ (liftA2 rem (readArray scratch 9) (pure (64 :: Int))) >>= writeArray scratch 16
            liftIO $ (liftA2 rem (liftA2 (+) (readArray scratch 13) (pure (1 :: Int))) (readArray scratch 11)) >>= writeArray scratch 17
            liftIO $ (liftA2 rem (liftA2 (+) (readArray scratch 14) (pure (1 :: Int))) (readArray scratch 11)) >>= writeArray scratch 18
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 19
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 20
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 21
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 22
            ifIO (liftA2 (==) (readArray scratch 10) (pure (0 :: Int))) (do
              liftIO $ (((liftA2 (+) (liftA2 (*) (readArray scratch 14) (readArray scratch 11)) (readArray scratch 13)) >>= readArray v_texels)) >>= writeArray scratch 19
              liftIO $ (((liftA2 (+) (liftA2 (*) (readArray scratch 14) (readArray scratch 11)) (readArray scratch 17)) >>= readArray v_texels)) >>= writeArray scratch 20
              liftIO $ (((liftA2 (+) (liftA2 (*) (readArray scratch 18) (readArray scratch 11)) (readArray scratch 13)) >>= readArray v_texels)) >>= writeArray scratch 21
              liftIO $ (((liftA2 (+) (liftA2 (*) (readArray scratch 18) (readArray scratch 11)) (readArray scratch 17)) >>= readArray v_texels)) >>= writeArray scratch 22
              pure ()) (do
              ifIO (liftA2 (==) (readArray scratch 10) (pure (1 :: Int))) (do
                liftIO $ (((liftA2 (+) (liftA2 (*) (readArray scratch 14) (readArray scratch 11)) (readArray scratch 13)) >>= readArray v_mip_one)) >>= writeArray scratch 19
                liftIO $ (((liftA2 (+) (liftA2 (*) (readArray scratch 14) (readArray scratch 11)) (readArray scratch 17)) >>= readArray v_mip_one)) >>= writeArray scratch 20
                liftIO $ (((liftA2 (+) (liftA2 (*) (readArray scratch 18) (readArray scratch 11)) (readArray scratch 13)) >>= readArray v_mip_one)) >>= writeArray scratch 21
                liftIO $ (((liftA2 (+) (liftA2 (*) (readArray scratch 18) (readArray scratch 11)) (readArray scratch 17)) >>= readArray v_mip_one)) >>= writeArray scratch 22
                pure ()) (do
                liftIO $ (((liftA2 (+) (liftA2 (*) (readArray scratch 14) (readArray scratch 11)) (readArray scratch 13)) >>= readArray v_mip_two)) >>= writeArray scratch 19
                liftIO $ (((liftA2 (+) (liftA2 (*) (readArray scratch 14) (readArray scratch 11)) (readArray scratch 17)) >>= readArray v_mip_two)) >>= writeArray scratch 20
                liftIO $ (((liftA2 (+) (liftA2 (*) (readArray scratch 18) (readArray scratch 11)) (readArray scratch 13)) >>= readArray v_mip_two)) >>= writeArray scratch 21
                liftIO $ (((liftA2 (+) (liftA2 (*) (readArray scratch 18) (readArray scratch 11)) (readArray scratch 17)) >>= readArray v_mip_two)) >>= writeArray scratch 22
                pure ())
              pure ())
            liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 19) (liftA2 (-) (pure (64 :: Int)) (readArray scratch 15))) (liftA2 (*) (readArray scratch 20) (readArray scratch 15))) >>= writeArray scratch 23
            liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 21) (liftA2 (-) (pure (64 :: Int)) (readArray scratch 15))) (liftA2 (*) (readArray scratch 22) (readArray scratch 15))) >>= writeArray scratch 24
            liftIO $ (liftA2 quot (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 23) (liftA2 (-) (pure (64 :: Int)) (readArray scratch 16))) (liftA2 (*) (readArray scratch 24) (readArray scratch 16))) (pure (2048 :: Int))) (pure (4096 :: Int))) >>= writeArray scratch 25
            liftIO $ (((readArray scratch 0) >>= \arg_0 -> (readArray scratch 25) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeArray scratch 0
            liftIO $ (liftA2 (+) (readArray scratch 7) (pure (1 :: Int))) >>= writeArray scratch 7
            pure ()
          liftIO $ (liftA2 (+) (readArray scratch 1) (pure (1 :: Int))) >>= writeArray scratch 1
          pure ()
        liftIO (readArray scratch 0) >>= throwE
        pure ()
        pure (0 :: Int)
  fn_benchmark
