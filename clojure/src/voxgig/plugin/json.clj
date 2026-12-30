(ns voxgig.plugin.json
  "The JSON parser, and the only one this port has.

  NO clojure.data.json AND NO cheshire (section 16). The library is
  allowed exactly one runtime dependency, `voxgig/struct`, which has no
  clojure port; everything else is what ships with clojure itself.
  Parsing the corpus is a hundred and fifty lines, and a hundred and fifty
  lines is cheaper than a `deps.edn` `:deps` map every embedding host
  inherits.

  A number written whole parses as a LONG where a double holds it
  exactly, and every other number as the DOUBLE `JSON.parse` gives."
  (:require [voxgig.plugin.types :as t]))

(defn- ws? [c] (contains? #{\space \tab \newline \return} c))

(defn- skip [^String s at]
  (loop [at at]
    (if (and (< at (count s)) (ws? (.charAt s at))) (recur (inc at)) at)))

(declare parse-value)

(defn- parse-string [^String s at]
  ;; at points at the opening quote.
  (loop [at (inc at) b (StringBuilder.)]
    (when (<= (count s) at) (throw (ex-info "unterminated string" {})))
    (let [c (.charAt s at)]
      (cond
        (= \" c) [(str b) (inc at)]
        (= \\ c)
        (let [e (.charAt s (inc at))]
          (case e
            \u (do (.append b (char (Integer/parseInt (subs s (+ at 2) (+ at 6)) 16)))
                   (recur (+ at 6) b))
            (do (.append b (case e \n \newline \t \tab \r \return \b \backspace
                                   \f \formfeed e))
                (recur (+ at 2) b))))
        :else (do (.append b c) (recur (inc at) b))))))

(def ^:private json-number
  #"-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][-+]?[0-9]+)?")

;; Beyond this a double no longer holds every whole number.
(def ^:private exact 9007199254740992)

(defn- whole
  "`JSON.parse` reads every number as a double, so a whole number a long
  would keep exactly, or could not hold, is rounded as one."
  [^String body]
  (let [n (when (< (count body) 18) (Long/parseLong body))]
    (if (and n (<= (- exact) n exact)) n (Double/parseDouble body))))

(defn- parse-number
  "JSON's number and nothing wider: the JVM's own readers take 01, +1, 1.
  and .5."
  [^String s at]
  (let [m (doto (re-matcher json-number s) (.region at (count s)))]
    (when-not (.lookingAt m) (throw (ex-info (str "unexpected input at " at) {})))
    (let [body (.group m)]
      [(if (re-find #"[.eE]" body) (Double/parseDouble body) (whole body))
       (.end m)])))

(defn- parse-seq
  "Both containers, since the only differences are the closing character
  and what each element contributes."
  [^String s at ^Character close step init]
  (loop [at (skip s (inc at)) acc init]
    (if (= close (.charAt s at))
      [acc (inc at)]
      (let [[acc at] (step s at acc)
            at (skip s at)]
        (case (.charAt s at)
          \, (recur (skip s (inc at)) acc)
          (do (when (not= close (.charAt s at))
                (throw (ex-info (str "expected " close " at " at) {})))
              [acc (inc at)]))))))

(defn- parse-entry [^String s at acc]
  (let [[k at] (parse-string s (skip s at))
        at (skip s at)]
    (when (not= \: (.charAt s at)) (throw (ex-info (str "expected : at " at) {})))
    (let [[v at] (parse-value s (skip s (inc at)))]
      [(assoc acc k v) at])))

(defn- parse-element [^String s at acc]
  (let [[v at] (parse-value s (skip s at))]
    [(conj acc v) at]))

(defn- parse-value [^String s at]
  (let [c (.charAt s at)]
    (cond
      (= \{ c) (parse-seq s at \} parse-entry {})
      (= \[ c) (parse-seq s at \] parse-element [])
      (= \" c) (parse-string s at)
      (.startsWith (subs s at) "true") [true (+ at 4)]
      (.startsWith (subs s at) "false") [false (+ at 5)]
      (.startsWith (subs s at) "null") [nil (+ at 4)]
      :else (parse-number s at))))

(defn parse
  "Parse a JSON document. Throws on malformed input."
  [^String text]
  (let [[v at] (parse-value text (skip text 0))
        at (skip text at)]
    (when (not= at (count text))
      (throw (ex-info (str "trailing input at " at) {})))
    v))

(defn parse-scalar
  "Parse, FALLING BACK TO THE STRING ITSELF - so `8080` is a number, `true`
  is a boolean, `{\"a\":1}` is a map, and `hello` is the string it looks
  like rather than a parse error. Section 9.5's environment values."
  [text]
  (try (parse text) (catch Exception _ text)))
