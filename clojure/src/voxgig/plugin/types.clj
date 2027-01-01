(ns voxgig.plugin.types
  "The value model, the error type, and the JSON writer.

  CLOJURE IS THE PORT WHERE THE VALUE MODEL COSTS NOTHING. Maps are not
  vectors, `nil` is a value a map can hold, `contains?` separates an
  authored null from an absent key, and `(= true 1)` is false. Every trap
  php, perl, lua and java document is absent here, so what is left is the
  two things clojure does make you decide.

  KEYS ARE STRINGS, NOT KEYWORDS. Idiomatic clojure would read
  `(:status entry)`, and every corpus value would then need converting on
  the way in and back on the way out - two conversions whose only job is
  to make a foreign document look native, and which lose the distinction
  between the key \"a\" and the keyword :a in a document that used both.
  The corpus is JSON; this port holds JSON.

  ORDER IS NEVER THE MAP'S. A clojure map past eight entries is a hash-map
  and `keys` on one is unordered, so every walk of a map goes through
  `sorted-keys`. That is not tidiness: without it a teardown order changes
  between two runs of the same process."
  (:refer-clojure :exclude [get]))

(def statuses
  "Section 5.1's seven statuses, and no more."
  ["declared" "loaded" "pending" "live" "failed" "loading" "closing"])

(def detail-order
  "Section 12's detail keys, in the order a message renders them. FIXED,
  not the map's: a message is a searchable log line, and a line whose
  fields move between runs is not."
  ["ref" "point" "name" "key" "spec" "refs" "kind" "directive" "cycle"
   "holders" "cause"])

(defn get
  "The value at a key, or nil. Absence and null read the same here."
  [m k]
  (when (map? m) (clojure.core/get m k)))

(defn has?
  "PRESENCE, which is what distinguishes an authored null from absence."
  [m k]
  (and (map? m) (contains? m k) true))

(defn sorted-keys
  "The keys of a map, SORTED - every walk of a map goes through here."
  [m]
  (if (map? m) (sort (keys m)) []))

(defn truthy
  "JSON truthiness, which clojure already agrees with: nil and false are
  its only falsey values, so 0 and \"\" count. It exists so the ports read
  alike at the sites that need it, and so a reader does not have to check
  whether the zero case was considered."
  [v]
  (not (or (nil? v) (false? v))))

(defn- nearest-double
  "The double nearest p/q, half to even, for 0 < p and 0 < q. `double` of a
  ratio rounds to sixteen digits first, which is a step off for some."
  [^java.math.BigInteger p ^java.math.BigInteger q]
  (let [gap (- (.bitLength p) (.bitLength q))]
    (cond
      (< 1025 gap) Double/POSITIVE_INFINITY
      (< gap -1076) 0.0
      :else
      (let [shift (int (- 55 gap))
            ^java.math.BigInteger top (if (pos? shift) (.shiftLeft p shift) p)
            ^java.math.BigInteger bottom (if (pos? shift) q (.shiftLeft q (- shift)))
            ^"[Ljava.math.BigInteger;" parts (.divideAndRemainder top bottom)
            ^java.math.BigInteger quo (aget parts 0)
            ^java.math.BigInteger rem (aget parts 1)
            ;; No double has a bit below 2^-1074.
            extra (int (max (- (.bitLength quo) 53) (- shift 1074)))
            head (.shiftRight quo extra)
            half (.compareTo (.subtract quo (.shiftLeft head extra))
                             (.shiftLeft java.math.BigInteger/ONE (dec extra)))
            up (or (pos? half) (and (zero? half) (or (pos? (.signum rem)) (.testBit head 0))))
            kept (if up (.add head java.math.BigInteger/ONE) head)]
        (Math/scalb (.doubleValue kept) (int (- extra shift)))))))

(defn- as-double
  "One of clojure's numbers, as the double nearest it."
  ^double [v]
  (if (ratio? v)
    (let [p (numerator v)
          near (double (nearest-double (.abs (biginteger p)) (biginteger (denominator v))))]
      (if (neg? p) (- near) near))
    (double v)))

(defn band-of
  "Any number, as the double the canonical takes it for: `true` and
  `\"2\"` are not bands, and clojure's `number?` excludes both. NaN is no
  band: it has no place in a sort."
  [v]
  (let [n (if (number? v) (as-double v) 0.0)]
    (if (Double/isNaN n) 0.0 n)))

(defn stable-sort-by
  "A STABLE sort by a key function.

  `sort-by` IS stable - it is `java.util.Arrays/sort` over an object array,
  documented stable. Stability is load-bearing: section 7's comparators
  fall through to a `pos` or ref tie-break that javascript's stable sort
  resolves BY POSITION, and a port that shuffled equal keys would order a
  teardown differently between two runs of one process. The name is kept
  so that one place in the port says so."
  [keyfn coll]
  (sort-by keyfn coll))

(defn same
  "JSON equality: same type, then same value.

  Clojure's `=` is type-strict across booleans, numbers and strings -
  `(= true 1)` and `(= \"1\" 1)` are both false - and it is STRICTER than
  javascript on numbers: `(= 1 1.0)` is false. `==` is the numeric
  comparison, so the two spellings of one number agree, which is what
  every other port does."
  [a b]
  (cond
    (and (number? a) (number? b)) (== a b)
    (and (map? a) (map? b))
    (and (= (count a) (count b))
         (every? (fn [[k v]] (and (contains? b k) (same v (clojure.core/get b k)))) a))
    (and (sequential? a) (sequential? b))
    (and (= (count a) (count b)) (every? identity (map same a b)))
    (or (sequential? a) (sequential? b) (map? a) (map? b)) false
    :else (= a b)))

;; --- JSON out ------------------------------------------------------
;;
;; The writer only. The parser is in `voxgig.plugin.json`, and neither is
;; `clojure.data.json`: section 16 permits ONE runtime dependency and
;; clojure has no port of it, so a `deps.edn` with a `:deps` map would be
;; a dependency every embedding host inherits for a hundred and fifty
;; lines of parser.

(defn- escape [^String s]
  (let [b (StringBuilder.)]
    (doseq [c s]
      (case c
        \" (.append b "\\\"")
        \\ (.append b "\\\\")
        \newline (.append b "\\n")
        \return (.append b "\\r")
        \tab (.append b "\\t")
        (if (< (int c) 0x20)
          (.append b (format "\\u%04x" (int c)))
          (.append b c))))
    (str b)))

;; The fewest digits that read back as the double. The doubles below a
;; power of two lie closer than those above it, so the text one step the
;; other way may read back where the nearest does not.
(defn- shortest [^double mag]
  (let [exact (java.math.BigDecimal. mag)]
    (loop [places 1]
      (let [near (.round exact (java.math.MathContext. (int places) java.math.RoundingMode/HALF_EVEN))
            other (if (neg? (.compareTo near exact))
                    (.add near (.ulp near))
                    (.subtract near (.ulp near)))]
        (cond
          (or (== mag (.doubleValue near)) (<= 17 places)) near
          (== mag (.doubleValue other)) other
          :else (recur (inc places)))))))

(defn- number-text
  "A double as `JSON.stringify` writes it: the fewest digits that read
  back, plain from 1e-6 up to 1e21 and with an exponent outside that. NaN
  and the infinities are null. `Double/toString` has a layout of its own,
  and writes the smallest double as 4.9E-324."
  [^double d]
  (cond
    (or (Double/isNaN d) (Double/isInfinite d)) "null"
    (zero? d) "0"
    :else
    (let [^java.math.BigDecimal found (shortest (Math/abs d))
          near (.stripTrailingZeros found)
          digits (str (.unscaledValue near))
          size (count digits)
          point (- size (.scale near))
          sign (if (neg? d) "-" "")]
      (cond
        (<= size point 21)
        (str sign digits (clojure.string/join (repeat (- point size) "0")))

        (< 0 point 22)
        (str sign (subs digits 0 point) "." (subs digits point))

        (< -6 point 1)
        (str sign "0." (clojure.string/join (repeat (- point) "0")) digits)

        :else
        (str sign (subs digits 0 1) (if (< 1 size) (str "." (subs digits 1)) "")
             (if (< point 1) "e-" "e+") (Math/abs (long (dec point))))))))

(defn encode
  "COMPACT JSON. A number is written as `JSON.stringify` writes it, and
  one of clojure's own numbers as the double nearest it."
  [v]
  (cond
    (nil? v) "null"
    (true? v) "true"
    (false? v) "false"
    (string? v) (str "\"" (escape v) "\"")
    (number? v) (number-text (as-double v))
    (map? v) (str "{" (clojure.string/join
                       ","
                       (map #(str "\"" (escape (str %)) "\":" (encode (clojure.core/get v %)))
                            (sorted-keys v)))
                  "}")
    (sequential? v) (str "[" (clojure.string/join "," (map encode v)) "]")
    :else "\"(opaque)\""))

(defn joined
  "A value where text was wanted, as the canonical's `+` joins it into a
  message: a number as JavaScript's `String` writes it, which names NaN
  and an infinity, and any other value as clojure writes it."
  [v]
  (if-not (number? v)
    (str v)
    (let [d (as-double v)]
      (cond
        (Double/isNaN d) "NaN"
        (Double/isInfinite d) (if (pos? d) "Infinity" "-Infinity")
        :else (number-text d)))))

;; --- errors --------------------------------------------------------

(defn format-error
  "`plugin/<code>: <text> [<key>=<value> ...]`

  Values render as COMPACT JSON, so a value containing a space or a
  bracket cannot break the parse, and a list renders as a JSON array. The
  bracket is absent entirely when no field applies."
  [code text details]
  (let [parts (for [k detail-order :when (has? details k)]
                (str k "=" (encode (get details k))))]
    (str "plugin/" code ": " text
         (if (empty? parts) "" (str " [" (clojure.string/join " " parts) "]")))))

(defn fail
  "Throw a section 12 error. One spelling, so every raise site reads the
  same. `ex-info` carries the code as DATA, which is what lets the corpus
  runner compare by code without parsing a message."
  ([code text] (fail code text {}))
  ([code text details]
   (throw (ex-info (format-error code text details)
                   {:plugin true :code code :text text :details details}))))

(defn code-of
  "The section 12 code of an error, or \"\" for one this library did not
  throw. The corpus compares by code, so the driver needs one place that
  knows how to read it."
  [e]
  (or (when (instance? clojure.lang.ExceptionInfo e)
        (:code (ex-data e)))
      ""))

(defn message-of [e]
  (if (instance? Throwable e) (or (.getMessage ^Throwable e) (str e)) (str e)))
