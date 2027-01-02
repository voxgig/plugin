(ns run
  "The whole suite: pure sections by direct call, driver sections by
  command list, and a coverage guard above both.

  A plain runner rather than clojure.test, for the same reason the port has
  no `deps.edn` `:deps` map: a conformance suite whose only job is to run
  one corpus and report which entries disagree does not need a framework,
  and `clojure.test`'s reporting is built for assertions rather than for
  539 rows each naming itself."
  (:require [voxgig.plugin :as p]
            [voxgig.plugin.types :as t]
            [voxgig.plugin.capability :as cap]
            [voxgig.plugin.corpus :as corpus]
            [voxgig.plugin.driver :as driver]
            [voxgig.plugin.graph :as graph]
            [voxgig.plugin.point :as point]
            [voxgig.plugin.ref :as r]
            [voxgig.plugin.resolve :as res]
            [voxgig.plugin.version :as v]
            [clojure.string :as str]))

(def pure-sections ["ref" "env" "version" "capability" "graph" "resolve" "config"])
(def driver-sections ["lifecycle" "order" "point" "export" "depend"
                      "declare" "state" "resource" "nest" "trace" "apply" "error"])

(defn- arg-at [e i] (get (or (t/get e "args") []) i))
(defn- in-of [e] (t/get e "in"))

(defn- subjects []
  (let [env #(p/apply-env (in-of %))
        rng #(v/parse-range (in-of %))
        capability #(cap/resolve-capability (t/get (in-of %) "req")
                                            (t/get (in-of %) "candidates"))
        gr #(graph/resolve-graph (in-of %))
        drive #(driver/drive (t/get % "in"))]
    (concat
     [["ref" {"parse" #(p/parse-ref (in-of %))
              "parsebad" #(p/parse-ref (in-of %))
              "format" #(p/format-ref (arg-at % 0) (arg-at % 1))
              "formatbad" #(p/format-ref (arg-at % 0) (arg-at % 1))
              "canon" #(r/canon-ref (in-of %))
              "name" #(p/check-name (in-of %))
              "tag" #(p/check-tag (in-of %))
              "bound" #(p/check-name (in-of %))
              "boundtag" #(p/check-tag (in-of %))}]
      ["env" {"option" env "value" env "toggle" env
              "profile" env "ambiguous" env "reserved" env}]
      ["version" {"range" rng "rangebad" rng
                  "satisfies" #(v/satisfies-range? (t/get (in-of %) "version")
                                                   (t/get (in-of %) "range"))}]
      ["capability" {"match" capability "nested" capability "rank" capability}]
      ["graph" {"resolve" gr "blocked" gr}]
      ["resolve" {"candidates" #(res/resolve-candidates (t/get (in-of %) "name")
                                                        (t/get (in-of %) "sources"))
                  "from" #(res/resolve-from (in-of %))}]
      ;; `config` picks its subject by group PREFIX rather than by name,
      ;; because the two functions split the section cleanly.
      ["config" (fn [group]
                  (cond
                    (str/starts-with? group "norm") #(p/normalize-config (in-of %))
                    (str/starts-with? group "opt") #(p/resolve-options (in-of %))
                    :else nil))]]
     (for [nm driver-sections] [nm (fn [_group] drive)]))))

(defn- subject-for [subjects group]
  (if (map? subjects) (t/get subjects group) (subjects group)))

;; Dispatch every group, and fail on a group the runner does not know - a
;; group silently not run is worse than a failure.
(defn- run-section [spec nm subjects state]
  (reduce
   (fn [state group]
     (if-let [f (subject-for subjects group)]
       (reduce (fn [state [i entry]]
                 (let [why (corpus/check entry f)]
                   (cond-> (update state :entries inc)
                     why (update :failures conj
                                 (str nm "/" (corpus/label group i entry) ": " why)))))
               state
               (map-indexed vector ((corpus/section spec nm) group)))
       (update state :failures conj (str nm ": corpus group with no subject: " group))))
   state
   (sort (keys (corpus/section spec nm)))))

;; EVERY CORPUS SECTION IS RUN. The per-section dispatch already fails on a
;; GROUP with no subject; this closes the level above, because a whole
;; SECTION the runner never mentions is a section silently not run.
(defn- coverage [spec entries]
  (let [primary (or (t/get spec "primary") {})
        ran (set (concat pure-sections driver-sections))
        missing (sort (remove ran (keys primary)))
        extra (sort (remove #(contains? primary %) ran))]
    (cond-> []
      ;; The corpus metadata block is what turns on strict entry validation
      ;; in every runner, so a corpus that lost it must not silently
      ;; downgrade this port's checking.
      (not= 1 (t/get (or (t/get spec "PLUGIN") {}) "version"))
      (conj "corpus PLUGIN.version must be 1")

      (seq missing) (conj (str "corpus sections no test runs: " (str/join ", " missing)))
      (seq extra) (conj (str "tests name sections the corpus does not have: "
                             (str/join ", " extra)))
      ;; A floor, not a fixture: the corpus grows, and a run that suddenly
      ;; covers a fraction of it is the failure worth catching.
      (< entries 400) (conj (str "only " entries " corpus entries reachable")))))

;; The corpus is JSON, so it cannot hold a value that is not data. A record
;; is a value: kept as given, never merged into (section 9.4).
(defrecord Agent [n])

(defn- native []
  (let [agent (->Agent 1)
        out (p/resolve-options
             {"ref" "acme"
              "hostdefaults" {"agent" {"keep" true} "nest" {"a" 1} "conn" agent}
              "doc" {"instance" {"acme" {"options" {"agent" agent
                                                    "nest" {"agent" agent}
                                                    "conn" {"a" 1}}}}}})]
    (cond-> []
      (not (identical? agent (get out "agent")))
      (conj "native: a record over a map is not kept as given")
      (not= {"a" 1 "agent" agent} (get out "nest"))
      (conj "native: maps no longer merge around a record")
      (not= {"a" 1} (get out "conn"))
      (conj "native: a map over a record does not replace it"))))

;; A ratio is a number to clojure, and no JSON document holds one.
(defn- ratio-band []
  (let [order (p/resolve-order [{:ref "a" :pos 0 :order {"band" 1}}
                                {:ref "b" :pos 1 :order {"band" 1/2}}
                                {:ref "c" :pos 2 :order {}}])]
    (cond-> []
      (not= ["c" "b" "a"] (vec order))
      (conj (str "native: a ratio band orders as " (vec order))))))

;; A ratio is read as the double nearest it. The oracle walks from a guess
;; to the double no neighbour beats, judging by exact arithmetic.
(defn- exact [^double x]
  (let [bd (BigDecimal. x)]
    (/ (bigint (.unscaledValue bd)) (bigint (.pow java.math.BigInteger/TEN (.scale bd))))))

(defn- nearest-of [r]
  (let [err (fn [x] (let [d (- r (exact x))] (if (neg? d) (- d) d)))
        even (fn [^double x] (even? (Double/doubleToLongBits x)))
        better (fn [a b] (let [ea (err a) eb (err b)]
                           (or (< ea eb) (and (= ea eb) (even a) (not (even b))))))]
    (loop [x (double r) n 0]
      (let [lo (Math/nextDown (double x)) hi (Math/nextUp (double x))]
        (cond
          (< 64 n) Double/NaN
          (better lo x) (recur lo (inc n))
          (better hi x) (recur hi (inc n))
          :else x)))))

(defn- nearest-ratio []
  (let [tied? (fn [a b]
                (= ["a" "b"] (vec (p/resolve-order [{:ref "a" :pos 0 :order {"band" a}}
                                                     {:ref "b" :pos 1 :order {"band" b}}]))))
        same? (fn [r want] (and (tied? r want) (tied? want r)))
        two (fn [n] (bigint (.pow (biginteger 2) (int n))))
        spread (concat
                (for [bits (range 54 1000 3)
                      :let [n (+ (two bits) (mod (* bits 2654435761) 1099511627776))
                            n (if (zero? (mod n 3)) (inc n) n)]
                      r [(/ n 3) (/ (- n) 3) (/ 1 n) (/ n 7)]]
                  r)
                ;; Below 2^-1022 a double keeps fewer bits.
                (for [k (range 1 200) r [(/ k (* 3 (two 1074))) (/ (inc (* 2 k)) (two 1075))]]
                  r))
        wrong (vec (remove #(same? % (nearest-of %)) spread))
        edge (- (two 1025) (two 971))
        past (/ (bigint (.pow (biginteger 10) 400)) 3)
        edges [[(/ (dec edge) 2) Double/MAX_VALUE "the ratio a half below halfway to 2^1024"]
               [(/ (inc edge) 2) Double/POSITIVE_INFINITY "the ratio a half above halfway to 2^1024"]
               [past Double/POSITIVE_INFINITY "a ratio past every double"]
               [(- past) Double/NEGATIVE_INFINITY "a ratio below every double"]
               [(/ 1 (two 1075)) 0.0 "half the least double"]
               [(/ 3 (two 1076)) Double/MIN_VALUE "three quarters of the least double"]
               [(/ 3 (two 1075)) (* 2 Double/MIN_VALUE) "one and a half of the least double"]
               [(/ 1 (bigint (.pow (biginteger 10) 400))) 0.0 "a ratio nearer zero than any double"]
               [(/ -1 (bigint (.pow (biginteger 10) 400))) 0.0 "a negative ratio nearer zero than any double"]]]
    (into (cond-> []
            (seq wrong)
            (conj (str "nearest: " (count wrong) " of " (count spread)
                       " ratios are not read as the double nearest, the first " (first wrong))))
          (for [[r want what] edges :when (not (same? r want))]
            (str "nearest: " what " is not read as " want)))))

;; JSON cannot state an infinite number, so the corpus holds none.
(defn- past-range []
  (let [value #(get-in (p/apply-env {"env" {"VOXGIG_PLUGIN_R_N" %} "refs" ["r"]})
                       ["options" "r" "n"])
        text #(try (t/encode %) (catch Exception e (str "throws " (.getMessage e))))
        want [["1e999" "null"] ["-1e999" "null"] ["1e21" "1e+21"]
              ["-1.5e300" "-1.5e+300"] ["10000000000000000000" "10000000000000000000"]
              ["9223372036854775807" "9223372036854776000"]]]
    (cond-> (vec (for [[in out] want :when (not= out (text (value in)))]
                   (str "past range: " in " is written as " (text (value in)))))
      (not= Double/POSITIVE_INFINITY (value "1e999"))
      (conj (str "past range: 1e999 is read as " (pr-str (value "1e999"))))
      (not= Double/NEGATIVE_INFINITY (value "-1e999"))
      (conj (str "past range: -1e999 is read as " (pr-str (value "-1e999")))))))

;; JSON cannot state NaN, so the corpus holds no band of it.
(defn- nan-band []
  (let [nan Double/NaN
        order (fn [& given]
                (clojure.string/join
                 " " (p/resolve-order
                      (for [[ref pos & band] given]
                        (cond-> {:ref ref :pos pos}
                          (seq band) (assoc :order {"band" (first band)}))))))
        pick (fn [& given]
               (let [out (point/point-provider
                          (vec (for [[ref band] given] {:ref ref :point "v" :fn nil :band band}))
                          {"kind" "provider"})]
                 (str (:ref (:winner out)) " over " (clojure.string/join " " (:shadowed out)))))
        hosted (fn [bands last]
                 (let [cmds (concat
                             [{"do" "host" "points" {"v" {"kind" "provider"}}}]
                             (for [[nm band] bands]
                               {"do" "ready" "ref" (str "provider$" nm) "definition" "provider"
                                "options" {"point" "v" "value" (clojure.string/upper-case nm)}
                                "order" {"band" band}})
                             [{"do" last "point" "v"}])
                       result (get (driver/drive (vec cmds)) "result")]
                   (if (sequential? result) (clojure.string/join " " result) (str result))))
        ;; Every third band is NaN, in a list long enough for the library sort
        ;; to check its comparator.
        long-ref #(format "f%02d" %)
        long-band #(if (zero? (mod % 3)) nan (mod (* % 13) 40))
        long-order #(apply order (for [i (range 96)] [(long-ref i) i (long-band i)]))
        long-pick #(apply pick (for [i (range 96)] [(long-ref i) (long-band i)]))
        ;; The rule's answer for that list, from a sort of whole numbers.
        zero-band #(if (zero? (mod % 3)) 0 (mod (* % 13) 40))
        want-order (clojure.string/join
                    " " (map long-ref (sort-by (juxt zero-band identity) (range 96))))
        want-pick (let [refs (map long-ref (sort-by (juxt (comp - zero-band) long-ref) (range 96)))]
                    (str (first refs) " over " (clojure.string/join " " (rest refs))))
        first [["a" nan] ["b" 1] ["c" 0]]
        second [["a" 1] ["b" nan] ["c" 0]]
        third [["a" nan] ["b" -1]]
        cases [["order: 1 then NaN" "a b" #(order ["b" 1 1] ["a" 0 nan])]
               ["order: NaN twice" "a b" #(order ["b" 1 nan] ["a" 0 nan])]
               ["order: 1, NaN, 0" "b c a" #(order ["a" 0 1] ["b" 1 nan] ["c" 2 0])]
               ["order: NaN twice and none" "a b c" #(order ["b" 1 nan] ["c" 2 nan] ["a" 0])]
               ["order: NaN then -1" "b a" #(order ["a" 0 nan] ["b" 1 -1])]
               ["pick: NaN twice" "a over b" #(pick ["b" nan] ["a" nan])]
               ["pick: 1, NaN, 2" "b over c a" #(pick ["c" 1] ["a" nan] ["b" 2])]
               ["pick: -1 then NaN" "a over b" #(pick ["b" -1] ["a" nan])]
               ["host NaN, 1, 0: order" "provider$a provider$c provider$b" #(hosted first "order")]
               ["host NaN, 1, 0: provider" "B" #(hosted first "provider")]
               ["host NaN, 1, 0: shadowed" "provider$a provider$c" #(hosted first "shadowed")]
               ["host 1, NaN, 0: order" "provider$b provider$c provider$a" #(hosted second "order")]
               ["host 1, NaN, 0: provider" "A" #(hosted second "provider")]
               ["host 1, NaN, 0: shadowed" "provider$b provider$c" #(hosted second "shadowed")]
               ["host NaN, -1: order" "provider$b provider$a" #(hosted third "order")]
               ["host NaN, -1: provider" "A" #(hosted third "provider")]
               ["host NaN, -1: shadowed" "provider$b" #(hosted third "shadowed")]
               ["order: 96, every third NaN" want-order long-order]
               ["pick: 96, every third NaN" want-pick long-pick]]]
    (vec (for [[nm want run] cases
               :let [got (try (run) (catch Throwable e (str "raised " (.getMessage e))))]
               :when (not= want got)]
           (str "nan band: " nm ": got " got ", want " want)))))

;; A number is written as `JSON.stringify` writes it. The corpus cannot
;; state NaN, an infinity or negative zero, and the reader gives none of
;; clojure's other numbers, so they are tried here.
(defn- numbers-written []
  (let [refused (fn [value]
                  (try
                    (p/resolve-options {"ref" "r" "shape" {"m" {"$MERGE" value}}})
                    "no error"
                    (catch clojure.lang.ExceptionInfo e (.getMessage e))
                    (catch Throwable e (str "raised " (.getName (class e)) ": " (.getMessage e)))))
        check (fn [value want]
                (let [got (try (t/encode value)
                               (catch Throwable e (str "raised " (.getName (class e)) ": " (.getMessage e))))
                      message (refused value)
                      head (str "plugin/plugin_shape_invalid: invalid $MERGE directive at m: " want " [")]
                  (concat
                   (when (not= want got) [(str "number: " want " is written as " got)])
                   (when-not (str/starts-with? message head)
                     [(str "number: " want " in a message: " message)]))))
        tiny Double/MIN_VALUE
        cases [[Double/NaN "null"] [Double/POSITIVE_INFINITY "null"] [Double/NEGATIVE_INFINITY "null"]
               [0.0 "0"] [-0.0 "0"]
               [9007199254740992.0 "9007199254740992"] [9007199254740994.0 "9007199254740994"]
               [9223372036854775808.0 "9223372036854776000"]
               [18446744073709551616.0 "18446744073709552000"]
               [1e21 "1e+21"] [1e-7 "1e-7"] [tiny "5e-324"]
               [Double/MAX_VALUE "1.7976931348623157e+308"]
               [1e20 "100000000000000000000"] [1e300 "1e+300"] [1e-6 "0.000001"]
               [0.30000000000000004 "0.30000000000000004"] [1.5 "1.5"] [100.0 "100"]
               [123456789012345680000.0 "123456789012345680000"] [1e16 "10000000000000000"]
               [999999999999999900000.0 "999999999999999900000"] [1e22 "1e+22"] [1e23 "1e+23"]
               [1.5e-10 "1.5e-10"] [4.35 "4.35"] [0.000001234 "0.000001234"] [1.2345e-7 "1.2345e-7"]
               [(* 3 tiny) "1.5e-323"] [2.2250738585072014e-308 "2.2250738585072014e-308"]
               [0.1 "0.1"] [(/ 1.0 3.0) "0.3333333333333333"] [5e-7 "5e-7"] [12345.678 "12345.678"]]
        hosts [[5 "5"] [(int 5) "5"] [(short 5) "5"] [(byte -128) "-128"]
               [9007199254740993 "9007199254740992"] [-9007199254740993 "-9007199254740992"]
               [9007199254740995 "9007199254740996"] [1152921504606846977 "1152921504606847000"]
               [Long/MAX_VALUE "9223372036854776000"] [Long/MIN_VALUE "-9223372036854776000"]
               [(float 0.5) "0.5"] [(float 0.1) "0.10000000149011612"]
               [18446744073709551615N "18446744073709552000"]
               [(bigint (.pow (biginteger 10) 400)) "null"]
               [(biginteger 9007199254740993) "9007199254740992"]
               [1e21M "1e+21"] [0.1M "0.1"] [9007199254740993M "9007199254740992"]
               [1/3 "0.3333333333333333"] [-3/2 "-1.5"] [1/10000000 "1e-7"]]
        signed (fn [text] (if (or (= "null" text) (= "0" text)) text (str "-" text)))]
    (vec (concat
          (mapcat (fn [[value text]] (concat (check value text) (check (- value) (signed text)))) cases)
          (mapcat (fn [[value text]] (check value text)) hosts)
          (check [1e300 -1e300 2.0 0.5 -0.0 Double/NaN {"b" -0.0 "a" [9007199254740993]}]
                 "[1e+300,-1e+300,2,0.5,0,null,{\"a\":[9007199254740992],\"b\":0}]")))))

;; A number where text is wanted is joined in as the canonical's `+` joins
;; it, which names NaN and an infinity.
(defn- numbers-joined []
  (let [said (fn [run]
               (try
                 (run)
                 "no error"
                 (catch clojure.lang.ExceptionInfo e (.getMessage e))
                 (catch Throwable e (str "raised " (.getName (class e)) ": " (.getMessage e)))))
        cases [[1e21 "1e+21"] [1e-7 "1e-7"] [100.0 "100"] [100 "100"]
               [0.30000000000000004 "0.30000000000000004"]
               [123456789012345680000.0 "123456789012345680000"] [1e300 "1e+300"]
               [Double/MIN_VALUE "5e-324"] [-2.5e-7 "-2.5e-7"] [-0.0 "0"]
               [9007199254740993 "9007199254740992"] [1/10000000 "1e-7"]
               [Double/NaN "NaN"] [Double/POSITIVE_INFINITY "Infinity"]
               [Double/NEGATIVE_INFINITY "-Infinity"]
               [(bigint (.pow (biginteger 10) 400)) "Infinity"]]]
    (vec (for [[value text] cases
               [head run] [["plugin/plugin_bad_range: invalid range: " #(v/parse-range value)]
                           ["plugin/plugin_bad_range: invalid version: " #(v/parse-version value)]
                           ["plugin/plugin_bad_name: invalid plugin name: " #(r/format-ref value "")]
                           ["plugin/plugin_bad_tag: invalid plugin tag: " #(r/format-ref "a" value)]]
               :let [got (said run)]
               :when (not= (str head text) (first (str/split got #" \[")))]
           (str "number: " head text " is " got)))))

;; A priority JSON cannot state, so the corpus holds none of these.
(defn- priorities []
  (let [nan Double/NaN
        inf Double/POSITIVE_INFINITY
        -inf Double/NEGATIVE_INFINITY
        rank (fn [& given]
               (str/join
                " " (map #(get % "ref")
                         (cap/resolve-capability
                          {"name" "s"}
                          (vec (for [[ref pos & priority] given]
                                 {"ref" ref "pos" pos
                                  "provides" (cond-> {"name" "s"}
                                               (seq priority) (assoc "priority" (first priority)))}))))))
        ;; Every step-th priority is NaN, in a list long enough for any sort.
        ;; The want is worked out here, NaN as 0 and then by place, and the
        ;; mark is the same sum in every port.
        long (fn [n step]
               (let [nan? #(zero? (mod % step))
                     key #(- (mod (* % 13) 40) 20)
                     want (sort-by (juxt #(if (nan? %) 0 (key %)) identity) (range n))]
                 [(= (apply rank (for [i (range n)] [(str "r" i) i (if (nan? i) nan (key i))]))
                     (str/join " " (map #(str "r" %) want)))
                  (reduce + (map-indexed #(* (inc %1) %2) want))]))
        whole 9007199254740992
        huge (bigint (.pow (biginteger 10) 400))
        cases [["NaN then -1" "b a" #(rank ["a" 0 nan] ["b" 1 -1])]
               ["NaN then 1" "a b" #(rank ["a" 0 nan] ["b" 1 1])]
               ["1 then NaN" "b a" #(rank ["a" 0 1] ["b" 1 nan])]
               ["-1 then NaN" "a b" #(rank ["a" 0 -1] ["b" 1 nan])]
               ["NaN twice" "a b" #(rank ["b" 1 nan] ["a" 0 nan])]
               ["NaN and none" "a b" #(rank ["b" 1 nan] ["a" 0])]
               ["none and NaN" "a b" #(rank ["b" 1] ["a" 0 nan])]
               ["1, NaN, -1" "c b a" #(rank ["a" 0 1] ["b" 1 nan] ["c" 2 -1])]
               ["infinite then 1e308" "b a" #(rank ["a" 0 inf] ["b" 1 1e308])]
               ["1e308 then infinite" "a b" #(rank ["a" 0 1e308] ["b" 1 inf])]
               ["-1e308 then -infinite" "b a" #(rank ["a" 0 -1e308] ["b" 1 -inf])]
               ["-infinite then -1e308" "a b" #(rank ["a" 0 -inf] ["b" 1 -1e308])]
               ["infinite twice" "a b" #(rank ["b" 1 inf] ["a" 0 inf])]
               ["-infinite twice" "a b" #(rank ["b" 1 -inf] ["a" 0 -inf])]
               ["infinite then -infinite" "b a" #(rank ["a" 0 inf] ["b" 1 -inf])]
               ["-infinite then infinite" "a b" #(rank ["a" 0 -inf] ["b" 1 inf])]
               ["0 then -0" "a b" #(rank ["b" 1 -0.0] ["a" 0 0])]
               ["-0 then 0" "a b" #(rank ["b" 1 0] ["a" 0 -0.0])]
               ["-0 among fractions" "d b c a" #(rank ["a" 0 0.5] ["b" 1 -0.0] ["c" 2 0] ["d" 3 -0.5])]
               ;; Clojure's own number types.
               ["two that share a double" "a b" #(rank ["b" 1 whole] ["a" 0 (inc whole)])]
               ["two that share a double, the other way" "a b" #(rank ["b" 1 (inc whole)] ["a" 0 whole])]
               ["a ratio" "c b a" #(rank ["a" 0 1] ["b" 1 1/2] ["c" 2])]
               ["a ratio below none" "b a" #(rank ["a" 0] ["b" 1 -1/3])]
               ["a BigDecimal" "c b a" #(rank ["a" 0 1] ["b" 1 0.5M] ["c" 2 0.25M])]
               ["a BigInt past a double, twice" "a b" #(rank ["b" 1 huge] ["a" 0 (* 10 huge)])]
               ["a BigInt past a double, then 1e308" "b a" #(rank ["a" 0 huge] ["b" 1 1e308])]
               ["an int, a float, a short and a byte" "d c b a"
                #(rank ["a" 0 (int 4)] ["b" 1 (float 3)] ["c" 2 (short 2)] ["d" 3 (byte 1)])]
               ["a BigInteger and an atomic" "b a"
                #(rank ["a" 0 (biginteger 7)] ["b" 1 (java.util.concurrent.atomic.AtomicLong. 3)])]
               ["96, every third NaN" [true 250013] #(long 96 3)]
               ["40, every third NaN" [true 14902] #(long 40 3)]
               ["128, every second NaN" [true 563670] #(long 128 2)]
               ["200, every fifth NaN" [true 2007400] #(long 200 5)]]]
    (vec (for [[nm want run] cases
               :let [got (try (run) (catch Throwable e (str "raised " (.getSimpleName (class e)))))]
               :when (not= want got)]
           (str "priority: " nm ": got " got ", want " want)))))

(defn -main [& _]
  (let [spec (corpus/corpus)
        all (subjects)
        state (reduce (fn [state [nm subs]] (run-section spec nm subs state))
                      {:failures [] :entries 0}
                      all)
        failures (concat (:failures state) (coverage spec (:entries state)) (native)
                         (ratio-band) (nearest-ratio) (past-range) (nan-band) (priorities)
                         (numbers-written) (numbers-joined))]
    (if (empty? failures)
      (do (println (str "clojure: " (:entries state) " corpus entries across "
                        (count all) " sections, all pass"))
          (System/exit 0))
      (do (doseq [f failures] (binding [*out* *err*] (println f)))
          (binding [*out* *err*]
            (println (str "\nclojure: " (count failures) " failure(s) of "
                          (:entries state) " entries")))
          (System/exit 1)))))

(-main)
