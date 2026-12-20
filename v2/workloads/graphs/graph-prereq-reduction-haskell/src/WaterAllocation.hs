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
  data_direct <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  data_closure <- newArray (0, 1023) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (371 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (32 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (32 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                    pure ()) (do
                    liftIO $ (((liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 3) (readArray scratch 2)) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 3) (pure (19 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (41 :: Int)))) (liftA2 (*) (readArray scratch 2) (readArray scratch 3))) (pure (83 :: Int))) (liftA2 (+) (pure (8 :: Int)) (liftA2 rem (readArray scratch 1) (pure (23 :: Int)))))))) >>= writeArray scratch 4
                    liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (32 :: Int))) (readArray scratch 3)) (((readArray scratch 4) >>= \test -> if test /= 0 then (pure (1 :: Int)) else (pure (0 :: Int)))) >>= uncurry (writeArray data_direct)
                    liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (32 :: Int))) (readArray scratch 3)) (((liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (32 :: Int))) (readArray scratch 3)) >>= readArray data_direct)) >>= uncurry (writeArray data_closure)
                    pure ())
                pure ())
            do
              liftIO $ (pure (30 :: Int)) >>= writeArray scratch 5
              whileIO (liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 5) (pure (0 :: Int))) (do
                liftIO $ (fmap (+ (-1)) (readArray scratch 5)) >>= writeArray scratch 5
                pure ()) (do
                do
                  liftIO $ (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) >>= writeArray scratch 6
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 6) (pure (32 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 6)) >>= writeArray scratch 6
                    pure ()) (do
                    ifIO (liftA2 (\a b -> fromEnum ((/=) a b)) (((liftA2 (+) (liftA2 (*) (readArray scratch 5) (pure (32 :: Int))) (readArray scratch 6)) >>= readArray data_direct)) (pure (0 :: Int))) (do
                      do
                        liftIO $ (liftA2 (+) (readArray scratch 6) (pure (1 :: Int))) >>= writeArray scratch 7
                        whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (pure (32 :: Int))) (do
                          liftIO $ (fmap (+ (1)) (readArray scratch 7)) >>= writeArray scratch 7
                          pure ()) (do
                          ifIO (liftA2 (\a b -> fromEnum ((/=) a b)) (((liftA2 (+) (liftA2 (*) (readArray scratch 6) (pure (32 :: Int))) (readArray scratch 7)) >>= readArray data_closure)) (pure (0 :: Int))) (do
                            liftIO $ liftA2 (,) (liftA2 (+) (liftA2 (*) (readArray scratch 5) (pure (32 :: Int))) (readArray scratch 7)) (pure (1 :: Int)) >>= uncurry (writeArray data_closure)
                            pure ()) (do
                            pure ())
                          pure ())
                      pure ()) (do
                      pure ())
                    pure ())
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 8) (pure (32 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 8)) >>= writeArray scratch 8
                pure ()) (do
                do
                  liftIO $ (liftA2 (+) (readArray scratch 8) (pure (1 :: Int))) >>= writeArray scratch 9
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 9) (pure (32 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 9)) >>= writeArray scratch 9
                    pure ()) (do
                    ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (((liftA2 (+) (liftA2 (*) (readArray scratch 8) (pure (32 :: Int))) (readArray scratch 9)) >>= readArray data_direct)) (pure (0 :: Int))) (do
                      throwE ContinueFlow
                      pure ()) (do
                      pure ())
                    liftIO $ (pure 0) >>= writeArray scratch 10
                    do
                      liftIO $ (liftA2 (+) (readArray scratch 8) (pure (1 :: Int))) >>= writeArray scratch 11
                      whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 11) (readArray scratch 9)) (do
                        liftIO $ (fmap (+ (1)) (readArray scratch 11)) >>= writeArray scratch 11
                        pure ()) (do
                        ifIO (((liftA2 (\a b -> fromEnum ((/=) a b)) (((liftA2 (+) (liftA2 (*) (readArray scratch 8) (pure (32 :: Int))) (readArray scratch 11)) >>= readArray data_direct)) (pure (0 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((/=) a b)) (((liftA2 (+) (liftA2 (*) (readArray scratch 11) (pure (32 :: Int))) (readArray scratch 9)) >>= readArray data_closure)) (pure (0 :: Int)))))) (do
                          liftIO $ (pure 1) >>= writeArray scratch 10
                          throwE BreakFlow
                          pure ()) (do
                          pure ())
                        pure ())
                    ifIO (fmap (\value -> fromEnum (value == 0)) (readArray scratch 10)) (do
                      liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (pure (11 :: Int)) (readArray scratch 8))) (liftA2 (*) (pure (17 :: Int)) (readArray scratch 9))) (pure (16777213 :: Int))) >>= writeArray scratch 0
                      pure ()) (do
                      pure ())
                    pure ())
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
