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
  data_position <- newArray (0, 101) 0 :: IO (IOUArray Int Int)
  data_tangent <- newArray (0, 101) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 15) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (43 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (6 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (17 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                    pure ()) (do
                    liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 2) (pure (17 :: Int))) (readArray scratch 3)) >>= writeArray scratch 4
                    liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (43 :: Int))) (liftA2 (*) (readArray scratch 1) (pure (17 :: Int)))) (liftA2 (*) (readArray scratch 2) (pure (51 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 3) (pure (3 :: Int))) (pure (29 :: Int)))) (pure (271 :: Int))) (pure (130 :: Int))) >>= uncurry (writeArray data_position)
                    liftIO $ liftA2 (,) (readArray scratch 4) (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (11 :: Int))) (liftA2 (*) (readArray scratch 2) (pure (13 :: Int)))) (liftA2 (*) (readArray scratch 1) (pure (17 :: Int)))) (pure (57 :: Int))) (pure (28 :: Int))) >>= uncurry (writeArray data_tangent)
                    pure ())
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 5) (pure (704 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 5)) >>= writeArray scratch 5
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (*) (readArray scratch 5) (pure (11 :: Int))) (pure (704 :: Int))) >>= writeArray scratch 6
                liftIO $ (liftA2 quot (readArray scratch 6) (pure (44 :: Int))) >>= writeArray scratch 7
                liftIO $ (liftA2 rem (readArray scratch 6) (pure (44 :: Int))) >>= writeArray scratch 8
                liftIO $ (liftA2 (+) (liftA2 (*) (liftA2 (*) (readArray scratch 8) (readArray scratch 8)) (liftA2 (-) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 8)) (liftA2 (*) (pure (3 :: Int)) (pure (44 :: Int))))) (liftA2 (*) (liftA2 (*) (pure (44 :: Int)) (pure (44 :: Int))) (pure (44 :: Int)))) >>= writeArray scratch 9
                liftIO $ (liftA2 (*) (liftA2 (*) (readArray scratch 8) (liftA2 (-) (readArray scratch 8) (pure (44 :: Int)))) (liftA2 (-) (readArray scratch 8) (pure (44 :: Int)))) >>= writeArray scratch 10
                liftIO $ (liftA2 (*) (liftA2 (*) (readArray scratch 8) (readArray scratch 8)) (liftA2 (-) (liftA2 (*) (pure (3 :: Int)) (pure (44 :: Int))) (liftA2 (*) (pure (2 :: Int)) (readArray scratch 8)))) >>= writeArray scratch 11
                liftIO $ (liftA2 (*) (liftA2 (*) (readArray scratch 8) (readArray scratch 8)) (liftA2 (-) (readArray scratch 8) (pure (44 :: Int)))) >>= writeArray scratch 12
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 13) (pure (6 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 13)) >>= writeArray scratch 13
                    pure ()) (do
                    liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 13) (pure (17 :: Int))) (readArray scratch 7)) >>= writeArray scratch 14
                    liftIO $ (liftA2 quot (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 9) (((readArray scratch 14) >>= readArray data_position))) (liftA2 (*) (readArray scratch 10) (((readArray scratch 14) >>= readArray data_tangent)))) (liftA2 (*) (readArray scratch 11) (((liftA2 (+) (readArray scratch 14) (pure (1 :: Int))) >>= readArray data_position)))) (liftA2 (*) (readArray scratch 12) (((liftA2 (+) (readArray scratch 14) (pure (1 :: Int))) >>= readArray data_tangent)))) (liftA2 (*) (liftA2 (*) (pure (44 :: Int)) (pure (44 :: Int))) (pure (44 :: Int)))) >>= writeArray scratch 15
                    liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (readArray scratch 15)) (pure (184 :: Int))) (liftA2 (*) (pure (11 :: Int)) (readArray scratch 13))) (pure (16777213 :: Int))) >>= writeArray scratch 0
                    pure ())
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
