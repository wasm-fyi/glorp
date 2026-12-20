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
  data_sides <- newArray (0, 175) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 18) 0 :: IO (IOUArray Int Int)
  let fn_sheet_page arg_index arg_pages = answer $ do
        liftIO (writeArray scratch 0 arg_index)
        liftIO (writeArray scratch 1 arg_pages)
        liftIO (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 0) (readArray scratch 1)) >>= \test -> if test /= 0 then (liftA2 (+) (readArray scratch 0) (pure (1 :: Int))) else (pure (0 :: Int)))) >>= throwE . Returned
        pure ()
      fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 2
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (131 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
            pure ()) (do
            liftIO $ (liftA2 (+) (pure (5 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (47 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (7 :: Int))) (pure (31 :: Int)))) (pure (158 :: Int)))) >>= writeArray scratch 4
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
            whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 6) (readArray scratch 4)) (pure ()) $ do
              liftIO $ (liftA2 (-) (readArray scratch 4) (readArray scratch 6)) >>= writeArray scratch 7
              liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 rem (readArray scratch 3) (pure (5 :: Int))) (pure (2 :: Int))) >>= \test -> if test /= 0 then (pure (24 :: Int)) else (pure (32 :: Int)))) >>= writeArray scratch 8
              liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (readArray scratch 8)) >>= \test -> if test /= 0 then (readArray scratch 7) else (readArray scratch 8))) >>= writeArray scratch 9
              liftIO $ (liftA2 (*) (liftA2 quot (liftA2 (+) (readArray scratch 9) (pure (3 :: Int))) (pure (4 :: Int))) (pure (4 :: Int))) >>= writeArray scratch 10
              do
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
                whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 11) (liftA2 quot (readArray scratch 10) (pure (4 :: Int)))) (do
                  liftIO $ (fmap (+ (1)) (readArray scratch 11)) >>= writeArray scratch 11
                  pure ()) (do
                  liftIO $ (liftA2 (*) (readArray scratch 11) (pure (2 :: Int))) >>= writeArray scratch 12
                  liftIO $ (liftA2 (-) (liftA2 (-) (readArray scratch 10) (pure (1 :: Int))) (readArray scratch 12)) >>= writeArray scratch 13
                  liftIO $ (((readArray scratch 13) >>= \arg_0 -> (readArray scratch 9) >>= \arg_1 -> fn_sheet_page arg_0 arg_1)) >>= writeArray scratch 14
                  liftIO $ (((readArray scratch 12) >>= \arg_0 -> (readArray scratch 9) >>= \arg_1 -> fn_sheet_page arg_0 arg_1)) >>= writeArray scratch 15
                  liftIO $ (((liftA2 (+) (readArray scratch 12) (pure (1 :: Int))) >>= \arg_0 -> (readArray scratch 9) >>= \arg_1 -> fn_sheet_page arg_0 arg_1)) >>= writeArray scratch 16
                  liftIO $ (((liftA2 (-) (readArray scratch 13) (pure (1 :: Int))) >>= \arg_0 -> (readArray scratch 9) >>= \arg_1 -> fn_sheet_page arg_0 arg_1)) >>= writeArray scratch 17
                  liftIO $ liftA2 (,) (readArray scratch 5) (((liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 14) (pure (0 :: Int))) >>= \test -> if test /= 0 then (pure (0 :: Int)) else (liftA2 (+) (readArray scratch 14) (readArray scratch 6)))) >>= uncurry (writeArray data_sides)
                  liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) (((liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 15) (pure (0 :: Int))) >>= \test -> if test /= 0 then (pure (0 :: Int)) else (liftA2 (+) (readArray scratch 15) (readArray scratch 6)))) >>= uncurry (writeArray data_sides)
                  ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 rem (readArray scratch 3) (pure (3 :: Int))) (pure (1 :: Int))) (do
                    liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 5) (pure (2 :: Int))) (((liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 17) (pure (0 :: Int))) >>= \test -> if test /= 0 then (pure (0 :: Int)) else (liftA2 (+) (readArray scratch 17) (readArray scratch 6)))) >>= uncurry (writeArray data_sides)
                    liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 5) (pure (3 :: Int))) (((liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 16) (pure (0 :: Int))) >>= \test -> if test /= 0 then (pure (0 :: Int)) else (liftA2 (+) (readArray scratch 16) (readArray scratch 6)))) >>= uncurry (writeArray data_sides)
                    pure ()) (do
                    liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 5) (pure (2 :: Int))) (((liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 16) (pure (0 :: Int))) >>= \test -> if test /= 0 then (pure (0 :: Int)) else (liftA2 (+) (readArray scratch 16) (readArray scratch 6)))) >>= uncurry (writeArray data_sides)
                    liftIO $ liftA2 (,) (liftA2 (+) (readArray scratch 5) (pure (3 :: Int))) (((liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 17) (pure (0 :: Int))) >>= \test -> if test /= 0 then (pure (0 :: Int)) else (liftA2 (+) (readArray scratch 17) (readArray scratch 6)))) >>= uncurry (writeArray data_sides)
                    pure ())
                  liftIO $ (liftA2 (+) (readArray scratch 5) (pure (4 :: Int))) >>= writeArray scratch 5
                  pure ())
              liftIO $ (liftA2 (+) (readArray scratch 6) (readArray scratch 9)) >>= writeArray scratch 6
              pure ()
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 18
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 18) (readArray scratch 5)) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 18)) >>= writeArray scratch 18
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (31 :: Int))) (liftA2 (*) (((readArray scratch 18) >>= readArray data_sides)) (pure (5 :: Int)))) (liftA2 rem (readArray scratch 18) (pure (4 :: Int)))) (pure (16777213 :: Int))) >>= writeArray scratch 2
                pure ())
            pure ())
        liftIO (readArray scratch 2) >>= throwE . Returned
        pure ()
  fn_benchmark
