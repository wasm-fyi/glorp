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
  v_label <- newArray (0, 9599) 0 :: IO (IOUArray Int Int)
  v_size <- newArray (0, 9599) 0 :: IO (IOUArray Int Int)
  v_mins <- newArray (0, 9599) 0 :: IO (IOUArray Int Int)
  v_maxs <- newArray (0, 9599) 0 :: IO (IOUArray Int Int)
  let whileIO predicate action = do
        condition <- liftIO predicate
        when condition (action >> whileIO predicate action)

      whenIO predicate action = do
        condition <- liftIO predicate
        when condition action

      fn_mix digest value = pure ((digest * 31 + value) `rem` 16777213)
      fn_root p_x = fmap (either id id) . runExceptT $ do
        v_x <- liftIO (newIORef p_x)
        v_node <- liftIO ((readIORef v_x) >>= newIORef)
        whileIO (liftA2 (/=) (((readIORef v_node) >>= readArray v_label)) (readIORef v_node)) $ do
          liftIO $ liftA2 (,) (readIORef v_node) (((((readIORef v_node) >>= readArray v_label)) >>= readArray v_label)) >>= uncurry (writeArray v_label)
          liftIO $ (((readIORef v_node) >>= readArray v_label)) >>= writeIORef v_node
        liftIO (readIORef v_node) >>= throwE
        pure (0 :: Int)
      fn_merge p_first p_second = fmap (either id id) . runExceptT $ do
        v_first <- liftIO (newIORef p_first)
        v_second <- liftIO (newIORef p_second)
        v_a <- liftIO ((((readIORef v_first) >>= \arg_0 -> fn_root arg_0)) >>= newIORef)
        v_b <- liftIO ((((readIORef v_second) >>= \arg_0 -> fn_root arg_0)) >>= newIORef)
        whenIO (liftA2 (/=) (readIORef v_a) (readIORef v_b)) $ do
          whenIO (((liftA2 (>) (((readIORef v_b) >>= readArray v_size)) (((readIORef v_a) >>= readArray v_size))) >>= \pass -> if pass then pure True else (((liftA2 (==) (((readIORef v_b) >>= readArray v_size)) (((readIORef v_a) >>= readArray v_size))) >>= \pass -> if pass then (liftA2 (<) (readIORef v_b) (readIORef v_a)) else pure False)))) $ do
            v_temp <- liftIO ((readIORef v_a) >>= newIORef)
            liftIO $ (readIORef v_b) >>= writeIORef v_a
            liftIO $ (readIORef v_temp) >>= writeIORef v_b
          liftIO $ liftA2 (,) (readIORef v_b) (readIORef v_a) >>= uncurry (writeArray v_label)
          liftIO $ liftA2 (,) (readIORef v_a) (liftA2 (+) (((readIORef v_a) >>= readArray v_size)) (((readIORef v_b) >>= readArray v_size))) >>= uncurry (writeArray v_size)
          whenIO (liftA2 (<) (((readIORef v_b) >>= readArray v_mins)) (((readIORef v_a) >>= readArray v_mins))) $ do
            liftIO $ liftA2 (,) (readIORef v_a) (((readIORef v_b) >>= readArray v_mins)) >>= uncurry (writeArray v_mins)
          whenIO (liftA2 (>) (((readIORef v_b) >>= readArray v_maxs)) (((readIORef v_a) >>= readArray v_maxs))) $ do
            liftIO $ liftA2 (,) (readIORef v_a) (((readIORef v_b) >>= readArray v_maxs)) >>= uncurry (writeArray v_maxs)
        liftIO (pure (0 :: Int)) >>= throwE
        pure (0 :: Int)
      fn_land p_p p_season = fmap (either id id) . runExceptT $ do
        v_p <- liftIO (newIORef p_p)
        v_season <- liftIO (newIORef p_season)
        v_x <- liftIO ((liftA2 rem (readIORef v_p) (pure (120 :: Int))) >>= newIORef)
        v_y <- liftIO ((liftA2 quot (readIORef v_p) (pure (120 :: Int))) >>= newIORef)
        liftIO (liftA2 quot (liftA2 rem (liftA2 (+) (liftA2 (*) (liftA2 (*) (liftA2 quot (readIORef v_x) (pure (9 :: Int))) (liftA2 quot (readIORef v_y) (pure (7 :: Int)))) (pure (5 :: Int))) (liftA2 rem (liftA2 (+) (liftA2 (+) (liftA2 (*) (readIORef v_x) (pure (79 :: Int))) (liftA2 (*) (readIORef v_y) (pure (43 :: Int)))) (liftA2 (*) (readIORef v_season) (pure (37 :: Int)))) (pure (53 :: Int)))) (pure (37 :: Int))) (pure (17 :: Int))) >>= throwE
        pure (0 :: Int)
      fn_benchmark = fmap (either id id) . runExceptT $ do
        v_digest <- liftIO ((pure (17 :: Int)) >>= newIORef)
        v_season <- liftIO ((pure (0 :: Int)) >>= newIORef)
        whileIO (liftA2 (<) (readIORef v_season) (pure (30 :: Int))) $ do
          v_p <- liftIO ((pure (0 :: Int)) >>= newIORef)
          whileIO (liftA2 (<) (readIORef v_p) (pure (9600 :: Int))) $ do
            liftIO $ liftA2 (,) (readIORef v_p) (readIORef v_p) >>= uncurry (writeArray v_label)
            liftIO $ liftA2 (,) (readIORef v_p) (pure (1 :: Int)) >>= uncurry (writeArray v_size)
            liftIO $ liftA2 (,) (readIORef v_p) (readIORef v_p) >>= uncurry (writeArray v_mins)
            liftIO $ liftA2 (,) (readIORef v_p) (readIORef v_p) >>= uncurry (writeArray v_maxs)
            liftIO $ (liftA2 (+) (readIORef v_p) (pure (1 :: Int))) >>= writeIORef v_p
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_p
          whileIO (liftA2 (<) (readIORef v_p) (pure (9600 :: Int))) $ do
            v_h <- liftIO ((((readIORef v_p) >>= \arg_0 -> (readIORef v_season) >>= \arg_1 -> fn_land arg_0 arg_1)) >>= newIORef)
            whenIO (liftA2 (/=) (readIORef v_h) (pure (0 :: Int))) $ do
              whenIO (((liftA2 (/=) (liftA2 rem (readIORef v_p) (pure (120 :: Int))) (pure (0 :: Int))) >>= \pass -> if pass then (liftA2 (==) (((liftA2 (-) (readIORef v_p) (pure (1 :: Int))) >>= \arg_0 -> (readIORef v_season) >>= \arg_1 -> fn_land arg_0 arg_1)) (readIORef v_h)) else pure False)) $ do
                void . liftIO $ ((readIORef v_p) >>= \arg_0 -> (liftA2 (-) (readIORef v_p) (pure (1 :: Int))) >>= \arg_1 -> fn_merge arg_0 arg_1)
              whenIO (((liftA2 (>=) (readIORef v_p) (pure (120 :: Int))) >>= \pass -> if pass then (liftA2 (==) (((liftA2 (-) (readIORef v_p) (pure (120 :: Int))) >>= \arg_0 -> (readIORef v_season) >>= \arg_1 -> fn_land arg_0 arg_1)) (readIORef v_h)) else pure False)) $ do
                void . liftIO $ ((readIORef v_p) >>= \arg_0 -> (liftA2 (-) (readIORef v_p) (pure (120 :: Int))) >>= \arg_1 -> fn_merge arg_0 arg_1)
            liftIO $ (liftA2 (+) (readIORef v_p) (pure (1 :: Int))) >>= writeIORef v_p
          liftIO $ (pure (0 :: Int)) >>= writeIORef v_p
          whileIO (liftA2 (<) (readIORef v_p) (pure (9600 :: Int))) $ do
            whenIO (liftA2 (/=) (((readIORef v_p) >>= \arg_0 -> (readIORef v_season) >>= \arg_1 -> fn_land arg_0 arg_1)) (pure (0 :: Int))) $ do
              v_r <- liftIO ((((readIORef v_p) >>= \arg_0 -> fn_root arg_0)) >>= newIORef)
              whenIO (liftA2 (==) (readIORef v_p) (((readIORef v_r) >>= readArray v_mins))) $ do
                liftIO $ (((readIORef v_digest) >>= \arg_0 -> (readIORef v_p) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
                liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_r) >>= readArray v_size)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
                liftIO $ (((readIORef v_digest) >>= \arg_0 -> (((readIORef v_r) >>= readArray v_maxs)) >>= \arg_1 -> fn_mix arg_0 arg_1)) >>= writeIORef v_digest
            liftIO $ (liftA2 (+) (readIORef v_p) (pure (1 :: Int))) >>= writeIORef v_p
          liftIO $ (liftA2 (+) (readIORef v_season) (pure (1 :: Int))) >>= writeIORef v_season
        liftIO (readIORef v_digest) >>= throwE
        pure (0 :: Int)
  fn_benchmark
