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
  data_head <- newArray (0, 95) 0 :: IO (IOUArray Int Int)
  data_next <- newArray (0, 1055) 0 :: IO (IOUArray Int Int)
  data_begin <- newArray (0, 1055) 0 :: IO (IOUArray Int Int)
  data_end <- newArray (0, 1055) 0 :: IO (IOUArray Int Int)
  data_stamp <- newArray (0, 1055) 0 :: IO (IOUArray Int Int)
  data_balance <- newArray (0, 1055) 0 :: IO (IOUArray Int Int)
  scratch <- newArray (0, 17) 0 :: IO (IOUArray Int Int)
  let fn_versionAt arg_key arg_effectiveDate arg_revision = answer $ do
        liftIO (writeArray scratch 0 arg_key)
        liftIO (writeArray scratch 1 arg_effectiveDate)
        liftIO (writeArray scratch 2 arg_revision)
        liftIO $ (fmap negate (pure (1 :: Int))) >>= writeArray scratch 3
        liftIO $ (((readArray scratch 0) >>= readArray data_head)) >>= writeArray scratch 4
        whileIO (liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 4) (pure (0 :: Int))) (pure ()) $ do
          ifIO (((((liftA2 (\a b -> fromEnum ((<=) a b)) (((readArray scratch 4) >>= readArray data_stamp)) (readArray scratch 2)) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<=) a b)) (((readArray scratch 4) >>= readArray data_begin)) (readArray scratch 1))))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 1) (((readArray scratch 4) >>= readArray data_end)))))) (do
            ifIO (((((liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 3) (pure (0 :: Int))) >>= \value -> if value /= 0 then pure 1 else (fmap signum (liftA2 (\a b -> fromEnum ((>) a b)) (((readArray scratch 4) >>= readArray data_stamp)) (((readArray scratch 3) >>= readArray data_stamp)))))) >>= \value -> if value /= 0 then pure 1 else (fmap signum (((liftA2 (\a b -> fromEnum ((==) a b)) (((readArray scratch 4) >>= readArray data_stamp)) (((readArray scratch 3) >>= readArray data_stamp))) >>= \value -> if value == 0 then pure 0 else (fmap signum (liftA2 (\a b -> fromEnum ((>) a b)) (readArray scratch 4) (readArray scratch 3)))))))) (do
              liftIO $ (readArray scratch 4) >>= writeArray scratch 3
              pure ()) (do
              pure ())
            pure ()) (do
            pure ())
          liftIO $ (((readArray scratch 4) >>= readArray data_next)) >>= writeArray scratch 4
          pure ()
        liftIO (readArray scratch 3) >>= throwE . Returned
        pure ()
      fn_benchmark = answer $ do
        liftIO $ (pure (17 :: Int)) >>= writeArray scratch 5
        do
          liftIO $ (pure (0 :: Int)) >>= writeArray scratch 6
          whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 6) (pure (41 :: Int))) (do
            liftIO $ (fmap (+ (1)) (readArray scratch 6)) >>= writeArray scratch 6
            pure ()) (do
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 7
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 7) (pure (96 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 7)) >>= writeArray scratch 7
                pure ()) (do
                liftIO $ liftA2 (,) (readArray scratch 7) (fmap negate (pure (1 :: Int))) >>= uncurry (writeArray data_head)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 8
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 8) (pure (1056 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 8)) >>= writeArray scratch 8
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 8) (pure (13 :: Int))) (liftA2 (*) (readArray scratch 6) (pure (31 :: Int)))) (pure (96 :: Int))) >>= writeArray scratch 9
                liftIO $ liftA2 (,) (readArray scratch 8) (((readArray scratch 9) >>= readArray data_head)) >>= uncurry (writeArray data_next)
                liftIO $ liftA2 (,) (readArray scratch 9) (readArray scratch 8) >>= uncurry (writeArray data_head)
                liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 quot (readArray scratch 8) (pure (96 :: Int))) (pure (31 :: Int))) (liftA2 (*) (liftA2 rem (readArray scratch 8) (pure (29 :: Int))) (pure (11 :: Int)))) (liftA2 (*) (readArray scratch 6) (pure (13 :: Int)))) (pure (733 :: Int))) >>= uncurry (writeArray data_begin)
                liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 (+) (liftA2 (+) (((readArray scratch 8) >>= readArray data_begin)) (pure (20 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 8) (pure (53 :: Int))) (liftA2 (*) (readArray scratch 6) (pure (19 :: Int)))) (pure (247 :: Int)))) >>= uncurry (writeArray data_end)
                liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 quot (readArray scratch 8) (pure (17 :: Int))) (pure (7 :: Int))) (liftA2 (*) (readArray scratch 6) (pure (43 :: Int)))) (liftA2 (*) (liftA2 rem (readArray scratch 8) (pure (31 :: Int))) (pure (13 :: Int)))) (pure (721 :: Int))) >>= uncurry (writeArray data_stamp)
                liftIO $ liftA2 (,) (readArray scratch 8) (liftA2 (-) (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 8) (pure (331 :: Int))) (liftA2 (*) (readArray scratch 6) (pure (131 :: Int)))) (pure (16303 :: Int))) (pure (7900 :: Int))) >>= uncurry (writeArray data_balance)
                pure ())
            do
              liftIO $ (pure (0 :: Int)) >>= writeArray scratch 10
              whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 10) (pure (913 :: Int))) (do
                liftIO $ (fmap (+ (1)) (readArray scratch 10)) >>= writeArray scratch 10
                pure ()) (do
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 10) (pure (37 :: Int))) (liftA2 (*) (readArray scratch 6) (pure (19 :: Int)))) (liftA2 (*) (liftA2 quot (readArray scratch 10) (pure (19 :: Int))) (pure (3 :: Int)))) (pure (913 :: Int))) >>= writeArray scratch 11
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 10) (pure (61 :: Int))) (liftA2 (*) (readArray scratch 6) (pure (131 :: Int)))) (pure (721 :: Int))) >>= writeArray scratch 12
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (*) (readArray scratch 10) (pure (23 :: Int))) (liftA2 (*) (readArray scratch 6) (pure (11 :: Int)))) (pure (12 :: Int))) >>= writeArray scratch 13
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 14
                liftIO $ (pure (0 :: Int)) >>= writeArray scratch 15
                do
                  liftIO $ (readArray scratch 13) >>= writeArray scratch 16
                  whileIO (liftA2 (\a b -> fromEnum ((<) a b)) (readArray scratch 16) (pure (96 :: Int))) (do
                    liftIO $ (liftA2 (+) (readArray scratch 16) (pure (12 :: Int))) >>= writeArray scratch 16
                    pure ()) (do
                    liftIO $ (((readArray scratch 16) >>= \arg_0 -> (readArray scratch 11) >>= \arg_1 -> (readArray scratch 12) >>= \arg_2 -> fn_versionAt arg_0 arg_1 arg_2)) >>= writeArray scratch 17
                    ifIO (liftA2 (\a b -> fromEnum ((>=) a b)) (readArray scratch 17) (pure (0 :: Int))) (do
                      liftIO $ (liftA2 (+) (readArray scratch 14) (((readArray scratch 17) >>= readArray data_balance))) >>= writeArray scratch 14
                      liftIO $ (fmap (+ (1)) (readArray scratch 15)) >>= writeArray scratch 15
                      pure ()) (do
                      pure ())
                    pure ())
                liftIO $ (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (+) (liftA2 (*) (readArray scratch 5) (pure (31 :: Int))) (readArray scratch 14)) (pure (64000 :: Int))) (liftA2 (*) (pure (131 :: Int)) (readArray scratch 15))) (readArray scratch 11)) (pure (16777213 :: Int))) >>= writeArray scratch 5
                pure ())
            pure ())
        liftIO (readArray scratch 5) >>= throwE . Returned
        pure ()
  fn_benchmark
