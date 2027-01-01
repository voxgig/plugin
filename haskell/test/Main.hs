-- | The haskell port's test runner.
--
-- NO TEST FRAMEWORK (§16): a @main@ that counts. It reports the entry
-- count as well as the pass, because "all pass" over zero entries is
-- the failure doc/plan/handover.md §4 warns about.

module Main (main) where

import Capability (resolveCapability)
import Config (normalizeConfig, resolveOptions)
import Corpus
import Data.Char (toUpper)
import Data.IORef
import Data.List (isPrefixOf, sort)
import Driver (drive)
import Env (applyEnv)
import Graph (resolveGraph)
import Order (resolveOrder)
import Point (Bound (..), pointProvider)
import Ref
import Resolve (resolveCandidates, resolveFrom)
import System.Exit (ExitCode (..), exitWith)
import Value
import Version (parseRange, satisfies)

-- | §15.3's @ref@ section, group by group. EVERY group must have a
-- subject: a group the runner does not know is a group silently not
-- run, which is worse than a failure.
refSubject :: String -> Maybe Subject
refSubject g = case g of
  _ | g `elem` ["name", "bound"] -> Just (\e -> return (VBool (checkname (vget e "in"))))
    | g `elem` ["tag", "boundtag"] -> Just (\e -> return (VBool (checktag (vget e "in"))))
    | g `elem` ["parse", "parsebad"] -> Just (\e -> parseRef (vget e "in"))
    | g `elem` ["format", "formatbad"] ->
        Just (\e -> let args = vget e "args" in VStr <$> formatRef (vat args 0) (vat args 1))
    | g == "canon" -> Just (\e -> VStr <$> canonRef (vget e "in"))
    | otherwise -> Nothing

-- --- version: the range grammar and the one predicate ------------------

versionSubject :: String -> Maybe Subject
versionSubject g
  | g `elem` ["range", "rangebad"] = Just (\e -> parseRange (vget e "in"))
  | g == "satisfies" =
      Just (\e -> let i = vget e "in" in VBool <$> satisfies (vget i "version") (vget i "range"))
  | otherwise = Nothing

-- --- capability: matching and the total rank ---------------------------

capabilitySubject :: String -> Maybe Subject
capabilitySubject g
  | g `elem` ["match", "nested", "rank"] =
      Just (\e -> let i = vget e "in" in resolveCapability (vget i "req") (vget i "candidates"))
  | otherwise = Nothing

-- --- resolve: name to candidate module ids -----------------------------

resolveSubject :: String -> Maybe Subject
resolveSubject "candidates" =
  Just (\e -> let i = vget e "in" in return (resolveCandidates (vget i "name") (vget i "sources")))
resolveSubject "from" = Just (\e -> return (resolveFrom (vget e "in")))
resolveSubject _ = Nothing

-- --- env: the lossy encoding, and its collision ------------------------

-- | Every group in @env@ is one call: the section is a single pure
-- function over the whole input.
envSubject :: String -> Maybe Subject
envSubject _ = Just (\e -> applyEnv (vget e "in"))

-- --- config: normalization and the ten-level ladder --------------------

-- | The prefix IS the dispatch: @norm*@ groups normalize, @opt*@ groups
-- resolve. A group with neither prefix gets no subject and fails
-- loudly, rather than being silently skipped.
configSubject :: String -> Maybe Subject
configSubject g
  | "norm" `isPrefixOf` g = Just (\e -> normalizeConfig (vget e "in"))
  | "opt" `isPrefixOf` g = Just (\e -> resolveOptions (vget e "in"))
  | otherwise = Nothing

-- --- graph: resolved/blocked, and the explanation ----------------------

graphSubject :: String -> Maybe Subject
graphSubject g
  | g `elem` ["resolve", "blocked"] = Just (\e -> resolveGraph (vget e "in"))
  | otherwise = Nothing

-- --- the twelve DRIVER sections ----------------------------------------

-- | Every entry carries @cmd@, and a port needs DOCS.md §4 to run them
-- — the probe catalog, the command vocabulary, and the canonical
-- observable @{status, open, log, result}@. Corpus files alone are not
-- enough, which is why C2 shipped both together.
driverSubject :: String -> Maybe Subject
driverSubject _ = Just (\e -> drive (vget e "in"))

-- --- json: an escaped surrogate, paired or alone -----------------------

-- | JSON libraries differ on a lone half, so the corpus holds none and the
-- reader is asked here.
surrogates :: IORef Tally -> IO ()
surrogates tally =
  mapM_
    ask
    [ ("\\ud83d\\ude00", "\x1F600")
    , ("\\ud83d", "\xFFFD")
    , ("\\ude00", "\xFFFD")
    , ("\\ud83d\\n", "\xFFFD\n")
    , ("\\ud83d\\u0041", "\xFFFD\&A")
    , ("\\ud83dA", "\xFFFD\&A")
    , ("\\ud83d\\ud83d\\ude00", "\xFFFD\x1F600")
    , ("\\ud83d\\u00", "refused") ]
  where
    ask (escaped, want) = do
      let text = "\"" ++ escaped ++ "\""
          got = either (const "refused") asStr (parseJson text)
      if got /= want
        then do
          modifyIORef' tally (\t -> t {tFailures = tFailures t + 1})
          putStrLn ("json: " ++ text ++ " is read as " ++ show got ++ ", want " ++ show want)
        else return ()

-- | The sections driven by a direct function call.
pureSections :: [String]
pureSections =
  ["ref", "version", "capability", "resolve", "env", "config", "graph"]

-- | The driver sections, in §15.3's order. Each entry is a command list
-- against a fresh host.
driverSections :: [String]
driverSections =
  [ "lifecycle", "order", "point", "export", "depend", "declare"
  , "state", "resource", "nest", "trace", "apply", "error" ]

-- | EVERY CORPUS SECTION IS RUN (AGENTS.md §"the layout to copy").
--
-- 'runSection' already fails on a GROUP with no subject. This closes the
-- level above: a whole SECTION the runner never mentions is a section
-- silently not run, and it would pass a suite that claims all 572
-- entries. Sixteen of the seventeen earlier ports carry this check; this
-- port shipped without it.
--
-- It also refuses a corpus with no @PLUGIN.version@, because that block
-- is what turns on strict entry validation in every runner and a corpus
-- that lost it must not silently downgrade this port's checking.
coverage :: Value -> IORef Tally -> IO ()
coverage cor tally = do
  let primary = vget cor "primary"
      meta = vget cor "PLUGIN"
      run = pureSections ++ driverSections
      bad msg = do
        modifyIORef' tally (\t -> t {tFailures = tFailures t + 1})
        putStrLn ("coverage: " ++ msg)

  if asNum (vget meta "version") /= 1
    then bad "corpus PLUGIN.version must be 1"
    else return ()

  mapM_
    (\name -> bad ("corpus section no test runs: " ++ name))
    [n | n <- sort (vkeys primary), n `notElem` run]

  mapM_
    (\name -> bad ("tests name a section the corpus does not have: " ++ name))
    [n | n <- run, not (vhas primary n)]

  -- A floor, not a fixture: the corpus grows, and a run that suddenly
  -- covers a fraction of it is the failure worth catching.
  t <- readIORef tally
  if tEntries t < 400
    then bad ("only " ++ show (tEntries t) ++ " corpus entries ran; the corpus has far more")
    else return ()

-- --- order: a band of NaN -------------------------------------------

nanJoined :: Value -> String
nanJoined = unwords . map asStr . vitems

-- | @(ref, band)@, with 'Nothing' for a feature that states no band.
-- @pos@ is the ref's place in the alphabet.
nanOrder :: [(String, Maybe Double)] -> IO String
nanOrder given = nanJoined <$> resolveOrder (VList (map binding given)) VNull
  where
    place r = sum [fromEnum c - fromEnum 'a' | c <- take 1 r]
    binding (r, band) =
      VMap
        ( [("ref", VStr r), ("pos", VNum (fromIntegral (place r)))]
            ++ maybe [] (\b -> [("order", VMap [("band", VNum b)])]) band )

nanPick :: [(String, Double)] -> IO String
nanPick given = do
  (winner, shadowed) <- pointProvider [Bound r "v" band Nothing Nothing | (r, band) <- given] False
  return (maybe "none" bRef winner ++ " over " ++ nanJoined shadowed)

nanHost :: [(String, Double)] -> String -> IO String
nanHost given lastly = do
  out <- drive (VList ([host] ++ map ready given ++ [ask]))
  return (case vget out "result" of
    result@(VList _) -> nanJoined result
    VStr result -> result
    _ -> "?")
  where
    host = VMap [("do", VStr "host"), ("points", VMap [("v", VMap [("kind", VStr "provider")])])]
    ask = VMap [("do", VStr lastly), ("point", VStr "v")]
    ready (r, band) =
      VMap
        [ ("do", VStr "ready")
        , ("ref", VStr ("provider$" ++ r))
        , ("definition", VStr "provider")
        , ("options", VMap [("point", VStr "v"), ("value", VStr (map toUpper r))])
        , ("order", VMap [("band", VNum band)]) ]

-- | JSON cannot state NaN, so the corpus holds no band of it.
nanBands :: IORef Tally -> IO ()
nanBands tally = mapM_ ask cases
  where
    nan = 0 / 0 :: Double
    first = [("a", nan), ("b", 1), ("c", 0)]
    second = [("a", 1), ("b", nan), ("c", 0)]
    third = [("a", nan), ("b", -1)]
    cases =
      [ ("order: 1 then NaN", "a b", nanOrder [("b", Just 1), ("a", Just nan)])
      , ("order: NaN then 1", "a b", nanOrder [("a", Just nan), ("b", Just 1)])
      , ("order: NaN twice", "a b", nanOrder [("b", Just nan), ("a", Just nan)])
      , ("order: 1, NaN, 0", "b c a", nanOrder [("a", Just 1), ("b", Just nan), ("c", Just 0)])
      , ("order: NaN twice and none", "a b c", nanOrder [("b", Just nan), ("c", Just nan), ("a", Nothing)])
      , ("order: NaN then -1", "b a", nanOrder [("a", Just nan), ("b", Just (-1))])
      , ("pick: NaN twice", "a over b", nanPick [("b", nan), ("a", nan)])
      , ("pick: 1, NaN, 2", "b over c a", nanPick [("c", 1), ("a", nan), ("b", 2)])
      , ("pick: -1 then NaN", "a over b", nanPick [("b", -1), ("a", nan)])
      , ("pick: NaN then -1", "a over b", nanPick [("a", nan), ("b", -1)])
      , ("host NaN, 1, 0: order", "provider$a provider$c provider$b", nanHost first "order")
      , ("host NaN, 1, 0: provider", "B", nanHost first "provider")
      , ("host NaN, 1, 0: shadowed", "provider$a provider$c", nanHost first "shadowed")
      , ("host 1, NaN, 0: order", "provider$b provider$c provider$a", nanHost second "order")
      , ("host 1, NaN, 0: provider", "A", nanHost second "provider")
      , ("host 1, NaN, 0: shadowed", "provider$b provider$c", nanHost second "shadowed")
      , ("host NaN, -1: order", "provider$b provider$a", nanHost third "order")
      , ("host NaN, -1: provider", "A", nanHost third "provider")
      , ("host NaN, -1: shadowed", "provider$b", nanHost third "shadowed") ]
    ask :: (String, String, IO String) -> IO ()
    ask (name, want, run) = do
      got <- run
      if got /= want
        then do
          modifyIORef' tally (\t -> t {tFailures = tFailures t + 1})
          putStrLn ("nan band: " ++ name ++ ": got " ++ got ++ ", want " ++ want)
        else return ()

main :: IO ()
main = do
  cor <- loadCorpus
  tally <- newIORef (Tally 0 0)

  runSection cor tally "ref" refSubject
  runSection cor tally "version" versionSubject
  runSection cor tally "capability" capabilitySubject
  runSection cor tally "resolve" resolveSubject
  runSection cor tally "env" envSubject
  runSection cor tally "config" configSubject
  runSection cor tally "graph" graphSubject
  surrogates tally

  mapM_ (\s -> runSection cor tally s driverSubject) driverSections

  coverage cor tally
  nanBands tally

  t <- readIORef tally
  if tEntries t == 0
    then putStrLn "haskell: no corpus entries ran" >> exitWith (ExitFailure 1)
    else
      if tFailures t > 0
        then do
          putStrLn ("\nhaskell: " ++ show (tFailures t) ++ " failure(s) of " ++ show (tEntries t) ++ " entries")
          exitWith (ExitFailure 1)
        else putStrLn ("haskell: " ++ show (tEntries t) ++ " corpus entries, all pass")
