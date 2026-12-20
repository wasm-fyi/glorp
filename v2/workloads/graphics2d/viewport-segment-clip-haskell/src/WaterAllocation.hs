{-# LANGUAGE ForeignFunctionInterface #-}

module WaterAllocation where

import Control.Applicative (liftA2)
import Control.Monad (void, when)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Except (ExceptT, catchE, runExceptT, throwE)
import Data.Array.IO (IOUArray, newArray, readArray, writeArray)
import Data.Bits ((.&.), (.|.), xor, shiftL, shiftR, complement)
import Data.Word (Word32)
import System.Mem (performGC)

data Flow = Returned Int | BreakFlow | ContinueFlow
type App = ExceptT Flow IO

answer :: App () -> IO Int
answer action = do
  outcome <- runExceptT action
  pure $ case outcome of
    Left (Returned value) -> value
    Right () -> 0
    _ -> error "Unexpected exit outside a loop"

whileIO :: IO Int -> App () -> App () -> App ()
whileIO condition step body = do
  active <- liftIO condition
  when (active /= 0) $ do
    more <- catchE (body >> pure True) $ \flow -> case flow of
      BreakFlow -> pure False
      ContinueFlow -> pure True
      Returned value -> throwE (Returned value)
    when more (step >> whileIO condition step body)

ifIO :: IO Int -> App () -> App () -> App ()
ifIO condition yes no = do
  decision <- liftIO condition
  if decision /= 0 then yes else no

foreign export ccall benchmark :: IO Word32

benchmark :: IO Word32
benchmark = do
  value <- program
  value `seq` performGC
  pure (fromIntegral value)

program :: IO Int
program = do
  data_endpoints <- newArray (0, 1919) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 25) 0 :: IO (IOUArray Int Int)
  let fn_clip arg_x0 arg_y0 arg_x1 arg_y1 = answer $ do
        liftIO (writeArray scratch 0 arg_x0)
        liftIO (writeArray scratch 1 arg_y0)
        liftIO (writeArray scratch 2 arg_x1)
        liftIO (writeArray scratch 3 arg_y1)
        liftIO $ (liftA2 (-) (readArray scratch 2) (readArray scratch 0)) >>= writeArray scratch 4
        liftIO $ (liftA2 (-) (readArray scratch 3) (readArray scratch 1)) >>= writeArray scratch 5
        liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
        liftIO $ (pure (1 :: Int)) >>= writeArray scratch 7
        liftIO $ (pure (1 :: Int)) >>= writeArray scratch 8
        liftIO $ (pure (1 :: Int)) >>= writeArray scratch 9
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 10) (pure (4 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 10)) >>= writeArray scratch 10
            pure ()) (do
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
            ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 10) (pure (0 :: Int))) (do
              liftIO $ (fmap negate (readArray scratch 4)) >>= writeArray scratch 11
              liftIO $ (readArray scratch 0) >>= writeArray scratch 12
              pure ()) (do
              ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 10) (pure (1 :: Int))) (do
                liftIO $ (readArray scratch 4) >>= writeArray scratch 11
                liftIO $ (liftA2 (-) (pure (191 :: Int)) (readArray scratch 0)) >>= writeArray scratch 12
                pure ()) (do
                ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 10) (pure (2 :: Int))) (do
                  liftIO $ (fmap negate (readArray scratch 5)) >>= writeArray scratch 11
                  liftIO $ (readArray scratch 1) >>= writeArray scratch 12
                  pure ()) (do
                  liftIO $ (readArray scratch 5) >>= writeArray scratch 11
                  liftIO $ (liftA2 (-) (pure (127 :: Int)) (readArray scratch 1)) >>= writeArray scratch 12
                  pure ())
                pure ())
              pure ())
            ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 11) (pure (0 :: Int))) (do
              ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 12) (pure (0 :: Int))) (do
                liftIO (pure (0 :: Int)) >>= throwE . Returned
                pure ()) (do
                pure ())
              throwE ContinueFlow
              pure ()) (do
              pure ())
            ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 11) (pure (0 :: Int))) (do
              liftIO $ (fmap negate (readArray scratch 11)) >>= writeArray scratch 13
              liftIO $ (fmap negate (readArray scratch 12)) >>= writeArray scratch 14
              ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (liftA2 (*) (readArray scratch 14) (readArray scratch 7)) (liftA2 (*) (readArray scratch 6) (readArray scratch 13))) (do
                liftIO $ (readArray scratch 14) >>= writeArray scratch 6
                liftIO $ (readArray scratch 13) >>= writeArray scratch 7
                pure ()) (do
                pure ())
              pure ()) (do
              ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 (*) (readArray scratch 12) (readArray scratch 9)) (liftA2 (*) (readArray scratch 8) (readArray scratch 11))) (do
                liftIO $ (readArray scratch 12) >>= writeArray scratch 8
                liftIO $ (readArray scratch 11) >>= writeArray scratch 9
                pure ()) (do
                pure ())
              pure ())
            pure ())
        ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (liftA2 (*) (readArray scratch 6) (readArray scratch 9)) (liftA2 (*) (readArray scratch 8) (readArray scratch 7))) (do
          liftIO (pure (0 :: Int)) >>= throwE . Returned
          pure ()) (do
          pure ())
        liftIO $ (liftA2 quot (liftA2 (+) (liftA2 (*) (readArray scratch 0) (readArray scratch 7)) (liftA2 (*) (readArray scratch 4) (readArray scratch 6))) (readArray scratch 7)) >>= writeArray scratch 15
        liftIO $ (liftA2 quot (liftA2 (+) (liftA2 (*) (readArray scratch 1) (readArray scratch 7)) (liftA2 (*) (readArray scratch 5) (readArray scratch 6))) (readArray scratch 7)) >>= writeArray scratch 16
        liftIO $ (liftA2 quot (liftA2 (+) (liftA2 (*) (readArray scratch 0) (readArray scratch 9)) (liftA2 (*) (readArray scratch 4) (readArray scratch 8))) (readArray scratch 9)) >>= writeArray scratch 17
        liftIO $ (liftA2 quot (liftA2 (+) (liftA2 (*) (readArray scratch 1) (readArray scratch 9)) (liftA2 (*) (readArray scratch 5) (readArray scratch 8))) (readArray scratch 9)) >>= writeArray scratch 18
        liftIO (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (+) (pure (1 :: Int)) (liftA2 (*) (pure (13 :: Int)) (readArray scratch 15))) (liftA2 (*) (pure (17 :: Int)) (readArray scratch 16))) (liftA2 (*) (pure (23 :: Int)) (readArray scratch 17))) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 18))) >>= throwE . Returned
        pure ()
      fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 19
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 20
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 20) (pure (63 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 20)) >>= writeArray scratch 20
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 21
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 21) (liftA2 quot (pure (1920 :: Int)) (pure (4 :: Int)))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 21)) >>= writeArray scratch 21
                pure ()) (do
                liftIO $ (liftA2 (*) (readArray scratch 21) (pure (4 :: Int))) >>= writeArray scratch 22
                liftIO $ liftA2 (,) (readArray scratch 22) (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 21) (pure (61 :: Int))) (liftA2 (*) (readArray scratch 20) (pure (17 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 21) (pure (37 :: Int))) (pure (11 :: Int)))) (pure (339 :: Int))) (pure (76 :: Int))) >>= uncurry (writeArray data_endpoints)
                liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 22) (pure (1 :: Int))) (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 21) (pure (19 :: Int))) (liftA2 (*) (readArray scratch 20) (pure (31 :: Int)))) (pure (281 :: Int))) (pure (70 :: Int))) >>= uncurry (writeArray data_endpoints)
                liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 22) (pure (2 :: Int))) (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 21) (pure (23 :: Int))) (liftA2 (*) (readArray scratch 20) (pure (47 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 21) (pure (17 :: Int))) (pure (3 :: Int)))) (pure (340 :: Int))) (pure (75 :: Int))) >>= uncurry (writeArray data_endpoints)
                liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 22) (pure (3 :: Int))) (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 21) (pure (53 :: Int))) (liftA2 (*) (readArray scratch 20) (pure (11 :: Int)))) (pure (278 :: Int))) (pure (67 :: Int))) >>= uncurry (writeArray data_endpoints)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 23
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 23) (liftA2 quot (pure (1920 :: Int)) (pure (4 :: Int)))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 23)) >>= writeArray scratch 23
                pure ()) (do
                liftIO $ (liftA2 (*) (readArray scratch 23) (pure (4 :: Int))) >>= writeArray scratch 24
                liftIO $ (((((readArray scratch 24) >>= readArray data_endpoints)) >>= \arg_0 -> (((liftA2 (+) (readArray scratch 24) (pure (1 :: Int))) >>= readArray data_endpoints)) >>= \arg_1 -> (((liftA2 (+) (readArray scratch 24) (pure (2 :: Int))) >>= readArray data_endpoints)) >>= \arg_2 -> (((liftA2 (+) (readArray scratch 24) (pure (3 :: Int))) >>= readArray data_endpoints)) >>= \arg_3 -> fn_clip arg_0 arg_1 arg_2 arg_3)) >>= writeArray scratch 25
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 19) (pure (31 :: Int))) (readArray scratch 25)) (liftA2 rem (readArray scratch 23) (pure (11 :: Int)))) (pure (16777213 :: Int))) >>= writeArray scratch 19
                pure ())
            pure ())
        liftIO (readArray scratch 19) >>= throwE . Returned
        pure ()
  fn_benchmark
