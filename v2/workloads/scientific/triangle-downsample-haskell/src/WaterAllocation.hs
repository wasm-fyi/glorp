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
  data_values <- newArray (0, 1154) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 18) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (41 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (1155 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (readArray scratch 2) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int)))) (pure (89 :: Int))) >>= writeArray scratch 3
                liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (44 :: Int))) >>= \test -> if test /= 0 then (readArray scratch 3) else (liftA2 (-) (pure (88 :: Int)) (readArray scratch 3)))) >>= writeArray scratch 4
                liftIO $ (((liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 rem (readArray scratch 2) (pure (79 :: Int))) (readArray scratch 1)) >>= \test -> if test /= 0 then (pure (800 :: Int)) else (pure (0 :: Int)))) >>= writeArray scratch 5
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (23 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (61 :: Int))) (pure (7 :: Int))) (readArray scratch 1)) (pure (29 :: Int)))) (readArray scratch 5)) >>= uncurry (writeArray data_values)
                pure ())
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (pure (64 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 7)) >>= writeArray scratch 7
                pure ()) (do
                liftIO $ (liftA2 (+) (pure (1 :: Int)) (liftA2 (*) (readArray scratch 7) (pure (18 :: Int)))) >>= writeArray scratch 8
                liftIO $ (liftA2 (+) (readArray scratch 8) (pure (18 :: Int))) >>= writeArray scratch 9
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 11
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
                do
                  liftIO $ (readArray scratch 9) >>= writeArray scratch 13
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 13) (liftA2 (+) (readArray scratch 9) (pure (18 :: Int)))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 13)) >>= writeArray scratch 13
                    pure ()) (do
                    ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 13) (pure (1155 :: Int))) (do
                      liftIO $ (liftA2 (+) (readArray scratch 10) (readArray scratch 13)) >>= writeArray scratch 10
                      liftIO $ (liftA2 (+) (readArray scratch 11) (((readArray scratch 13) >>= readArray data_values))) >>= writeArray scratch 11
                      liftIO $ (fmap (+ (1)) (readArray scratch 12)) >>= writeArray scratch 12
                      pure ()) (do
                      pure ())
                    pure ())
                liftIO $ (readArray scratch 8) >>= writeArray scratch 14
                liftIO $ (fmap negate (pure (1 :: Int))) >>= writeArray scratch 15
                do
                  liftIO $ (readArray scratch 8) >>= writeArray scratch 16
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 16) (readArray scratch 9)) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 16)) >>= writeArray scratch 16
                    pure ()) (do
                    liftIO $ (liftA2 (-) (liftA2 (*) (liftA2 (-) (readArray scratch 16) (readArray scratch 6)) (liftA2 (-) (readArray scratch 11) (liftA2 (*) (readArray scratch 12) (((readArray scratch 6) >>= readArray data_values))))) (liftA2 (*) (liftA2 (-) (((readArray scratch 16) >>= readArray data_values)) (((readArray scratch 6) >>= readArray data_values))) (liftA2 (-) (readArray scratch 10) (liftA2 (*) (readArray scratch 12) (readArray scratch 6))))) >>= writeArray scratch 17
                    liftIO $ (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 17) (pure (0 :: Int))) >>= \test -> if test /= 0 then (fmap negate (readArray scratch 17)) else (readArray scratch 17))) >>= writeArray scratch 18
                    ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 18) (readArray scratch 15)) (do
                      liftIO $ (readArray scratch 16) >>= writeArray scratch 14
                      liftIO $ (readArray scratch 18) >>= writeArray scratch 15
                      pure ()) (do
                      pure ())
                    pure ())
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 14) (pure (7 :: Int)))) (((readArray scratch 14) >>= readArray data_values))) (pure (16777213 :: Int))) >>= writeArray scratch 0
                liftIO $ (readArray scratch 14) >>= writeArray scratch 6
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
