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
  data_tile <- newArray (0, 1535) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 14) 0 :: IO (IOUArray Int Int)
  let fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 0
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 1
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (pure (37 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 1)) >>= writeArray scratch 1
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (1536 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 (+) (pure (19 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 rem (readArray scratch 2) (pure (48 :: Int))) (pure (3 :: Int))) (liftA2 (*) (liftA2 quot (readArray scratch 2) (pure (48 :: Int))) (pure (11 :: Int)))) (readArray scratch 1)) (pure (43 :: Int)))) >>= uncurry (writeArray data_tile)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 3
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (6 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 3)) >>= writeArray scratch 3
                pure ()) (do
                liftIO $ (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 1) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 3) (pure (5 :: Int)))) (pure (44 :: Int))) (pure (7 :: Int))) >>= writeArray scratch 4
                liftIO $ (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 1) (pure (5 :: Int))) (liftA2 (*) (readArray scratch 3) (pure (11 :: Int)))) (pure (36 :: Int))) (pure (9 :: Int))) >>= writeArray scratch 5
                liftIO $ (liftA2 (+) (pure (10 :: Int)) (liftA2 rem (liftA2 (+) (readArray scratch 1) (liftA2 (*) (readArray scratch 3) (pure (9 :: Int)))) (pure (21 :: Int)))) >>= writeArray scratch 6
                liftIO $ (liftA2 (+) (pure (8 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 1) (pure (7 :: Int))) (liftA2 (*) (readArray scratch 3) (pure (3 :: Int)))) (pure (18 :: Int)))) >>= writeArray scratch 7
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 8) (pure (32 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 8)) >>= writeArray scratch 8
                    pure ()) (do
                    ifIO (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 8) (readArray scratch 5)) >>= \value -> if value /= 0 then pure 1 else (fmap signum (liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 8) (liftA2 (+) (readArray scratch 5) (readArray scratch 7)))))) (do
                      throwE ContinueFlow
                      pure ()) (do
                      pure ())
                    do
                      liftIO $ (pure (0 :: Int)) >>= writeArray scratch 9
                      whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 9) (pure (48 :: Int))) (do
                        liftIO $ (fmap (+ (1)) (readArray scratch 9)) >>= writeArray scratch 9
                        pure ()) (do
                        ifIO (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 9) (readArray scratch 4)) >>= \value -> if value /= 0 then pure 1 else (fmap signum (liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 9) (liftA2 (+) (readArray scratch 4) (readArray scratch 6)))))) (do
                          throwE ContinueFlow
                          pure ()) (do
                          pure ())
                        liftIO $ (liftA2 (+) (liftA2 (*) (liftA2 (-) (readArray scratch 9) (readArray scratch 4)) (pure (11 :: Int))) (liftA2 (*) (liftA2 (-) (readArray scratch 8) (readArray scratch 5)) (pure (29 :: Int)))) >>= writeArray scratch 10
                        liftIO $ (liftA2 (+) (pure (48 :: Int)) (liftA2 rem (liftA2 (+) (readArray scratch 10) (liftA2 (*) (readArray scratch 3) (pure (19 :: Int)))) (pure (172 :: Int)))) >>= writeArray scratch 11
                        liftIO $ (liftA2 (+) (pure (61 :: Int)) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 3) (pure (41 :: Int))) (liftA2 (*) (readArray scratch 10) (pure (3 :: Int)))) (pure (195 :: Int)))) >>= writeArray scratch 12
                        liftIO $ (liftA2 (+) (liftA2 (*) (readArray scratch 8) (pure (48 :: Int))) (readArray scratch 9)) >>= writeArray scratch 13
                        liftIO $ liftA2 (,) (readArray scratch 13) (liftA2 quot (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 11) (readArray scratch 12)) (liftA2 (*) (liftA2 (-) (pure (255 :: Int)) (readArray scratch 11)) (((readArray scratch 13) >>= readArray data_tile)))) (pure (127 :: Int))) (pure (255 :: Int))) >>= uncurry (writeArray data_tile)
                        pure ())
                    pure ())
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 14
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 14) (pure (1536 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 14)) >>= writeArray scratch 14
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 0) (pure (31 :: Int))) (((readArray scratch 14) >>= readArray data_tile))) (liftA2 rem (readArray scratch 14) (pure (67 :: Int)))) (pure (16777213 :: Int))) >>= writeArray scratch 0
                pure ())
            pure ())
        liftIO (readArray scratch 0) >>= throwE . Returned
        pure ()
  fn_benchmark
