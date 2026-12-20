{-# LANGUAGE ForeignFunctionInterface #-}

module WaterAllocation where

import Control.Applicative (liftA2)
import Control.Monad (void, when)
import Control.Monad.IO.Class (liftIO)
import Control.Monad.Trans.Except (runExceptT, throwE)
import Data.Array.IO (IOUArray, newArray, readArray, writeArray)
import Data.IORef
import Data.Word (Word32)

foreign export ccall benchmark :: IO Word32
benchmark :: IO Word32
benchmark = fmap fromIntegral runApplication

runApplication :: IO Int
runApplication = do
  v_left <- newArray (0, 319) 0 :: IO (IOUArray Int Int)
  v_right <- newArray (0, 300) 0 :: IO (IOUArray Int Int)
  v_score <- newArray (0, 97262) 0 :: IO (IOUArray Int Int)
  v_step <- newArray (0, 97262) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_revision <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_revision) (pure (12 :: Int))) $ do
          v_i <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_i) (pure (320 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_i) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (liftA2 quot (readIORef v_i) (pure (7 :: Int))) (pure (8191 :: Int))) (liftA2 (*) (readIORef v_i) (pure (131 :: Int)))) (liftA2 (*) (readIORef v_revision) (liftA2 rem (readIORef v_i) (pure (43 :: Int))))) (pure (79 :: Int))) >>= uncurry (writeArray v_left)
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
          v_j <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_j) (pure (301 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_j) (((liftA2 (+) (readIORef v_j) (liftA2 (*) (liftA2 quot (readIORef v_j) (pure (63 :: Int))) (pure (3 :: Int)))) >>= readArray v_left)) >>= uncurry (writeArray v_right)
            whenIO (liftA2 (==) (liftA2 rem (liftA2 (+) (readIORef v_j) (readIORef v_revision)) (pure (11 :: Int))) (pure (0 :: Int))) $ do
              liftIO $ liftA2 (,) (readIORef v_j) (liftA2 rem (liftA2 (+) (((readIORef v_j) >>= readArray v_right)) (readIORef v_j)) (pure (79 :: Int))) >>= uncurry (writeArray v_right)
            liftIO $ (liftA2 (+) (readIORef v_j) (pure (1 :: Int))) >>= writeIORef v_j
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_i
          whileIO (liftA2 (<=) (readIORef v_i) (pure (320 :: Int))) $ do
            liftIO $ liftA2 (,) (liftA2 (*) (readIORef v_i) (pure (302 :: Int))) (liftA2 (*) (readIORef v_i) (pure (3 :: Int))) >>= uncurry (writeArray v_score)
            liftIO $ liftA2 (,) (liftA2 (*) (readIORef v_i) (pure (302 :: Int))) (pure (1 :: Int)) >>= uncurry (writeArray v_step)
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_j
          whileIO (liftA2 (<=) (readIORef v_j) (pure (301 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_j) (liftA2 (*) (readIORef v_j) (pure (4 :: Int))) >>= uncurry (writeArray v_score)
            liftIO $ liftA2 (,) (readIORef v_j) (pure (2 :: Int)) >>= uncurry (writeArray v_step)
            liftIO $ (liftA2 (+) (readIORef v_j) (pure (1 :: Int))) >>= writeIORef v_j
          liftIO $ (pure (1 :: Int)) >>= writeIORef v_i
          whileIO (liftA2 (<=) (readIORef v_i) (pure (320 :: Int))) $ do
            liftIO $ (pure (1 :: Int)) >>= writeIORef v_j
            whileIO (liftA2 (<=) (readIORef v_j) (pure (301 :: Int))) $ do
              v_cell <- liftIO ((liftA2 (+) (liftA2 (*) (readIORef v_i) (pure (302 :: Int))) (readIORef v_j)) >>= newIORef)
              v_subCost <- liftIO ((pure (6 :: Int)) >>= newIORef)
              whenIO (liftA2 (==) (((liftA2 (-) (readIORef v_i) (pure (1 :: Int))) >>= readArray v_left)) (((liftA2 (-) (readIORef v_j) (pure (1 :: Int))) >>= readArray v_right))) $ do
                liftIO $ (pure (0 :: Int)) >>= writeIORef v_subCost
              v_best <- liftIO ((liftA2 (+) (((liftA2 (-) (readIORef v_cell) (pure (303 :: Int))) >>= readArray v_score)) (readIORef v_subCost)) >>= newIORef)
              v_move <- liftIO ((pure (0 :: Int)) >>= newIORef)
              whenIO (liftA2 (<) (liftA2 (+) (((liftA2 (-) (readIORef v_cell) (pure (302 :: Int))) >>= readArray v_score)) (pure (3 :: Int))) (readIORef v_best)) $ do
                liftIO $ (liftA2 (+) (((liftA2 (-) (readIORef v_cell) (pure (302 :: Int))) >>= readArray v_score)) (pure (3 :: Int))) >>= writeIORef v_best
                liftIO $ (pure (1 :: Int)) >>= writeIORef v_move
              whenIO (liftA2 (<) (liftA2 (+) (((liftA2 (-) (readIORef v_cell) (pure (1 :: Int))) >>= readArray v_score)) (pure (4 :: Int))) (readIORef v_best)) $ do
                liftIO $ (liftA2 (+) (((liftA2 (-) (readIORef v_cell) (pure (1 :: Int))) >>= readArray v_score)) (pure (4 :: Int))) >>= writeIORef v_best
                liftIO $ (pure (2 :: Int)) >>= writeIORef v_move
              liftIO $ liftA2 (,) (readIORef v_cell) (readIORef v_best) >>= uncurry (writeArray v_score)
              liftIO $ liftA2 (,) (readIORef v_cell) (readIORef v_move) >>= uncurry (writeArray v_step)
              liftIO $ (liftA2 (+) (readIORef v_j) (pure (1 :: Int))) >>= writeIORef v_j
            liftIO $ (liftA2 (+) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
          liftIO $ (pure (320 :: Int)) >>= writeIORef v_i
          liftIO $ (pure (301 :: Int)) >>= writeIORef v_j
          liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((liftA2 (+) (liftA2 (*) (readIORef v_i) (pure (302 :: Int))) (readIORef v_j)) >>= readArray v_score)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
          whileIO (((liftA2 (/=) (readIORef v_i) (pure (0 :: Int))) >>= \pass -> if pass then pure True else (liftA2 (/=) (readIORef v_j) (pure (0 :: Int))))) $ do
            v_move <- liftIO ((((liftA2 (+) (liftA2 (*) (readIORef v_i) (pure (302 :: Int))) (readIORef v_j)) >>= readArray v_step)) >>= newIORef)
            liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_move) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            whenIO (liftA2 (/=) (readIORef v_move) (pure (2 :: Int))) $ do
              liftIO $ (liftA2 (-) (readIORef v_i) (pure (1 :: Int))) >>= writeIORef v_i
            whenIO (liftA2 (/=) (readIORef v_move) (pure (1 :: Int))) $ do
              liftIO $ (liftA2 (-) (readIORef v_j) (pure (1 :: Int))) >>= writeIORef v_j
          liftIO $ (liftA2 (+) (readIORef v_revision) (pure (1 :: Int))) >>= writeIORef v_revision
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
