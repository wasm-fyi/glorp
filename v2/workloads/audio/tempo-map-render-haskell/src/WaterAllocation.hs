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
  data_tempoTicks <- newArray (0, 72) 0 :: IO (IOUArray Int Int)
  data_tempoValues <- newArray (0, 72) 0 :: IO (IOUArray Int Int)
  data_eventTicks <- newArray (0, 368) 0 :: IO (IOUArray Int Int)
  data_eventVoices <- newArray (0, 368) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 13) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (29 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            liftIO $ liftA2 (,) (pure (0 :: Int)) (pure (0 :: Int)) >>= uncurry (writeArray data_tempoTicks)
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (73 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 2) (pure (0 :: Int))) (do
                  liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (liftA2 (+) (((liftA2 (-) (readArray scratch 2) (pure (1 :: Int))) >>= readArray data_tempoTicks)) (pure (41 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (151 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (37 :: Int)))) (pure (487 :: Int)))) >>= uncurry (writeArray data_tempoTicks)
                  pure ()) (do
                  pure ())
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (pure (240000 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (6713 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (11807 :: Int)))) (pure (700000 :: Int)))) >>= uncurry (writeArray data_tempoValues)
                pure ())
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (369 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 4)) >>= writeArray scratch 4
                pure ()) (do
                liftIO $ (liftA2 (+) (readArray scratch 3) (liftA2 (+) (pure (3 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (17 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 4) (pure (21 :: Int))) (pure (31 :: Int)))) (pure (71 :: Int))))) >>= writeArray scratch 3
                liftIO $ liftA2 (,) (readArray scratch 4) (readArray scratch 3) >>= uncurry (writeArray data_eventTicks)
                liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 4) (pure (31 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (17 :: Int)))) (pure (163 :: Int))) >>= uncurry (writeArray data_eventVoices)
                pure ())
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
            liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 9) (pure (369 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 9)) >>= writeArray scratch 9
                pure ()) (do
                liftIO $ (((readArray scratch 9) >>= readArray data_eventTicks)) >>= writeArray scratch 10
                whileIO (((liftA2 (\a b -> fromEnum ((<) a b)) (liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) (pure (73 :: Int))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<=) a b)) (((liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) >>= readArray data_tempoTicks)) (readArray scratch 10))))) (pure ()) $ do
                  liftIO $ (((liftA2 (+) (readArray scratch 5) (pure (1 :: Int))) >>= readArray data_tempoTicks)) >>= writeArray scratch 11
                  liftIO $ (liftA2 (+) (liftA2 (*) (liftA2 (-) (readArray scratch 11) (readArray scratch 6)) (((readArray scratch 5) >>= readArray data_tempoValues))) (readArray scratch 8)) >>= writeArray scratch 12
                  liftIO $ (liftA2 (+) (readArray scratch 7) (liftA2 quot (readArray scratch 12) (pure (480 :: Int)))) >>= writeArray scratch 7
                  liftIO $ (liftA2 rem (readArray scratch 12) (pure (480 :: Int))) >>= writeArray scratch 8
                  liftIO $ (readArray scratch 11) >>= writeArray scratch 6
                  liftIO $ (fmap (+ (1)) (readArray scratch 5)) >>= writeArray scratch 5
                  pure ()
                liftIO $ (liftA2 (+) (liftA2 (*) (liftA2 (-) (readArray scratch 10) (readArray scratch 6)) (((readArray scratch 5) >>= readArray data_tempoValues))) (readArray scratch 8)) >>= writeArray scratch 13
                liftIO $ (liftA2 (+) (readArray scratch 7) (liftA2 quot (readArray scratch 13) (pure (480 :: Int)))) >>= writeArray scratch 7
                liftIO $ (liftA2 rem (readArray scratch 13) (pure (480 :: Int))) >>= writeArray scratch 8
                liftIO $ (readArray scratch 10) >>= writeArray scratch 6
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (liftA2 rem (readArray scratch 7) (pure (100003 :: Int)))) (liftA2 (*) (pure (7 :: Int)) (((readArray scratch 9) >>= readArray data_eventVoices)))) (liftA2 (*) (pure (13 :: Int)) (readArray scratch 5))) (readArray scratch 8)) (pure (16777213 :: Int))) >>= writeArray scratch 0
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
