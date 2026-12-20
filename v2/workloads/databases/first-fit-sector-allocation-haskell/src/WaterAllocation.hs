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
  data_occupied <- newArray (0, 639) 0 :: IO (IOUArray Int Int)
  data_origins <- newArray (0, 70) 0 :: IO (IOUArray Int Int)
  data_lengths <- newArray (0, 70) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 11) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (31 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (640 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray data_occupied)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (71 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 3) (pure (0 :: Int)) >>= uncurry (writeArray data_lengths)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (1196 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 4)) >>= writeArray scratch 4
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (19 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 4) (pure (71 :: Int))) (pure (17 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (11 :: Int)))) (pure (71 :: Int))) >>= writeArray scratch 5
                do
                  liftIO $ (((readArray scratch 5) >>= readArray data_origins)) >>= writeArray scratch 6
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 6) (liftA2 (+) (((readArray scratch 5) >>= readArray data_origins)) (((readArray scratch 5) >>= readArray data_lengths)))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 6)) >>= writeArray scratch 6
                    pure ()) (do
                    liftIO $ liftA2 (,) (readArray scratch 6) (pure (0 :: Int)) >>= uncurry (writeArray data_occupied)
                    pure ())
                liftIO $ liftA2 (,) (readArray scratch 5) (pure (0 :: Int)) >>= uncurry (writeArray data_lengths)
                ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 rem (liftA2 (+) (readArray scratch 4) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int)))) (pure (11 :: Int))) (pure (3 :: Int))) (do
                  liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (readArray scratch 5)) (pure (1 :: Int))) (pure (16777213 :: Int))) >>= writeArray scratch 0
                  throwE ContinueFlow
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 (+) (pure (2 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (19 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 4) (pure (59 :: Int))) (pure (7 :: Int)))) (pure (33 :: Int)))) >>= writeArray scratch 7
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
                liftIO $ (fmap negate (pure (1 :: Int))) >>= writeArray scratch 9
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 10) (pure (640 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 10)) >>= writeArray scratch 10
                    pure ()) (do
                    ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (((readArray scratch 10) >>= readArray data_occupied)) (pure (0 :: Int))) (do
                      liftIO $ (fmap (+ (1)) (readArray scratch 8)) >>= writeArray scratch 8
                      ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 8) (readArray scratch 7)) (do
                        liftIO $ (liftA2 (+) (liftA2 (-) (readArray scratch 10) (readArray scratch 7)) (pure (1 :: Int))) >>= writeArray scratch 9
                        throwE BreakFlow
                        pure ()) (do
                        pure ())
                      pure ()) (do
                      liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
                      pure ())
                    pure ())
                ifIO (liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 9) (pure (0 :: Int))) (do
                  liftIO $ liftA2 (,) (readArray scratch 5) (readArray scratch 9) >>= uncurry (writeArray data_origins)
                  liftIO $ liftA2 (,) (readArray scratch 5) (readArray scratch 7) >>= uncurry (writeArray data_lengths)
                  do
                    liftIO $ (readArray scratch 9) >>= writeArray scratch 11
                    whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 11) (liftA2 (+) (readArray scratch 9) (readArray scratch 7))) (do
                      liftIO $ (fmap (+ (1)) (readArray scratch 11)) >>= writeArray scratch 11
                      pure ()) (do
                      liftIO $ liftA2 (,) (readArray scratch 11) (pure (1 :: Int)) >>= uncurry (writeArray data_occupied)
                      pure ())
                  pure ()) (do
                  pure ())
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 (*) (pure (7 :: Int)) (liftA2 (+) (readArray scratch 9) (pure (1 :: Int))))) (liftA2 (*) (pure (13 :: Int)) (readArray scratch 7))) (readArray scratch 5)) (pure (16777213 :: Int))) >>= writeArray scratch 0
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
