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
  data_energy <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  data_outages <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  data_delivered <- newArray (0, 3071) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 22) 0 :: IO (IOUArray Int Int)
  let fn_lesser arg_first arg_second = answer $ do
        liftIO (writeArray scratch 0 arg_first)
        liftIO (writeArray scratch 1 arg_second)
        liftIO (((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 0) (readArray scratch 1)) >>= \test -> if test /= 0 then (readArray scratch 0) else (readArray scratch 1))) >>= throwE . Returned
        pure ()
      fn_benchmark = answer $ do
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 2
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 2) (pure (3072 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 2)) >>= writeArray scratch 2
            pure ()) (do
            liftIO $ liftA2 (,) (readArray scratch 2) (liftA2 rem (liftA2 (*) (pure (7 :: Int)) (readArray scratch 2)) (pure (49 :: Int))) >>= uncurry (writeArray data_energy)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray data_outages)
            liftIO $ liftA2 (,) (readArray scratch 2) (pure (0 :: Int)) >>= uncurry (writeArray data_delivered)
            pure ())
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 3
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 4
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 4) (pure (72 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 4)) >>= writeArray scratch 4
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 5
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 5) (pure (32 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 5)) >>= writeArray scratch 5
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (7 :: Int)) (readArray scratch 5)) (liftA2 (*) (pure (29 :: Int)) (readArray scratch 4))) (liftA2 (*) (pure (3 :: Int)) (liftA2 quot (readArray scratch 4) (pure (9 :: Int))))) (pure (73 :: Int))) >>= writeArray scratch 6
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 8) (pure (96 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 8)) >>= writeArray scratch 8
                    pure ()) (do
                    liftIO $ (liftA2 (+) (readArray scratch 5) (liftA2 (*) (pure (32 :: Int)) (readArray scratch 8))) >>= writeArray scratch 9
                    liftIO $ (liftA2 (-) (liftA2 (-) (pure (100 :: Int)) (readArray scratch 6)) (liftA2 rem (liftA2 (*) (pure (17 :: Int)) (readArray scratch 9)) (pure (32 :: Int)))) >>= writeArray scratch 10
                    ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 10) (pure (0 :: Int))) (do
                      liftIO $ (liftA2 (+) (readArray scratch 7) (liftA2 quot (liftA2 (*) (liftA2 rem (liftA2 (*) (pure (13 :: Int)) (readArray scratch 9)) (pure (61 :: Int))) (readArray scratch 10)) (pure (100 :: Int)))) >>= writeArray scratch 7
                      pure ()) (do
                      pure ())
                    ifIO (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 6) (pure (50 :: Int))) (do
                      liftIO $ (((liftA2 (+) (pure (3 :: Int)) (liftA2 rem (readArray scratch 9) (pure (11 :: Int)))) >>= \arg_0 -> (((readArray scratch 9) >>= readArray data_energy)) >>= \arg_1 -> fn_lesser arg_0 arg_1)) >>= writeArray scratch 11
                      liftIO $ liftA2 (,) (readArray scratch 9) (liftA2 (-) (((readArray scratch 9) >>= readArray data_energy)) (readArray scratch 11)) >>= uncurry (writeArray data_energy)
                      liftIO $ (liftA2 (+) (readArray scratch 7) (readArray scratch 11)) >>= writeArray scratch 7
                      pure ()) (do
                      pure ())
                    pure ())
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 12
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 12) (pure (2 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 12)) >>= writeArray scratch 12
                    pure ()) (do
                    do
                      liftIO $ (pure (0 :: Int)) >>= writeArray scratch 13
                      whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 13) (pure (96 :: Int))) (do
                        liftIO $ (fmap (+ (1)) (readArray scratch 13)) >>= writeArray scratch 13
                        pure ()) (do
                        liftIO $ (liftA2 (+) (readArray scratch 5) (liftA2 (*) (pure (32 :: Int)) (readArray scratch 13))) >>= writeArray scratch 14
                        liftIO $ (((liftA2 (\a b -> fromEnum ((==) a b)) (liftA2 rem (liftA2 quot (readArray scratch 14) (pure (32 :: Int))) (pure (3 :: Int))) (pure (0 :: Int))) >>= \test -> if test /= 0 then (pure (0 :: Int)) else (pure (1 :: Int)))) >>= writeArray scratch 15
                        ifIO (liftA2 (\a b -> fromEnum ((==) a b)) (readArray scratch 15) (readArray scratch 12)) (do
                          liftIO $ (liftA2 (+) (liftA2 (+) (pure (2 :: Int)) (liftA2 rem (liftA2 (*) (pure (7 :: Int)) (readArray scratch 14)) (pure (31 :: Int)))) (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (7 :: Int)) (readArray scratch 4)) (readArray scratch 5)) (pure (12 :: Int)))) >>= writeArray scratch 16
                          liftIO $ liftA2 (,) (readArray scratch 14) (((readArray scratch 16) >>= \arg_0 -> (readArray scratch 7) >>= \arg_1 -> fn_lesser arg_0 arg_1)) >>= uncurry (writeArray data_delivered)
                          ifIO (liftA2 (\a b -> fromEnum ((<) a b)) (((readArray scratch 14) >>= readArray data_delivered)) (readArray scratch 16)) (do
                            liftIO $ liftA2 (,) (readArray scratch 14) (fmap (+ (1)) (((readArray scratch 14) >>= readArray data_outages))) >>= uncurry (writeArray data_outages)
                            pure ()) (do
                            pure ())
                          liftIO $ (liftA2 (-) (readArray scratch 7) (((readArray scratch 14) >>= readArray data_delivered))) >>= writeArray scratch 7
                          pure ()) (do
                          pure ())
                        pure ())
                    pure ())
                do
                  liftIO $ (pure (0 :: Int)) >>= writeArray scratch 17
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 17) (pure (96 :: Int))) (do
                    liftIO $ (fmap (+ (1)) (readArray scratch 17)) >>= writeArray scratch 17
                    pure ()) (do
                    liftIO $ (liftA2 (+) (readArray scratch 5) (liftA2 (*) (pure (32 :: Int)) (readArray scratch 17))) >>= writeArray scratch 18
                    liftIO $ (liftA2 (-) (liftA2 (+) (pure (49 :: Int)) (liftA2 rem (readArray scratch 18) (pure (43 :: Int)))) (((readArray scratch 18) >>= readArray data_energy))) >>= writeArray scratch 19
                    liftIO $ (((readArray scratch 19) >>= \arg_0 -> (((liftA2 (+) (pure (3 :: Int)) (liftA2 rem (readArray scratch 18) (pure (11 :: Int)))) >>= \arg_0 -> (readArray scratch 7) >>= \arg_1 -> fn_lesser arg_0 arg_1)) >>= \arg_1 -> fn_lesser arg_0 arg_1)) >>= writeArray scratch 20
                    liftIO $ liftA2 (,) (readArray scratch 18) (liftA2 (+) (((readArray scratch 18) >>= readArray data_energy)) (readArray scratch 20)) >>= uncurry (writeArray data_energy)
                    liftIO $ (liftA2 (-) (readArray scratch 7) (readArray scratch 20)) >>= writeArray scratch 7
                    pure ())
                pure ())
            liftIO $ (liftA2 (+) (pure (17 :: Int)) (readArray scratch 4)) >>= writeArray scratch 21
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 22
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 22) (pure (3072 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 22)) >>= writeArray scratch 22
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 21)) (liftA2 (*) (pure (13 :: Int)) (((readArray scratch 22) >>= readArray data_energy)))) (liftA2 (*) (pure (17 :: Int)) (((readArray scratch 22) >>= readArray data_outages)))) (liftA2 (*) (pure (7 :: Int)) (((readArray scratch 22) >>= readArray data_delivered)))) (pure (16777213 :: Int))) >>= writeArray scratch 21
                pure ())
            liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (pure (31 :: Int)) (readArray scratch 3)) (readArray scratch 21)) (pure (16777213 :: Int))) >>= writeArray scratch 3
            pure ())
        liftIO (readArray scratch 3) >>= throwE . Returned
        pure ()
  fn_benchmark
