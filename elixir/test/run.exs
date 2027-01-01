# The whole suite: pure sections by direct call, driver sections by
# command list, and a coverage guard above both.
#
# A plain runner rather than ExUnit, for the same reason the port has no
# hex dependencies: a conformance suite whose only job is to run one
# corpus and report which entries disagree does not need a framework, and
# adding one would make `make test` depend on a mix project nobody else in
# this repo has.

Code.require_file("corpus.exs", __DIR__)
Code.require_file("driver.exs", __DIR__)

defmodule Run do
  alias Voxgig.Plugin
  alias Voxgig.Plugin.Capability
  alias Voxgig.Plugin.Graph
  alias Voxgig.Plugin.Resolve
  alias Voxgig.Plugin.Types
  alias Voxgig.Plugin.Version

  @pure ~w(ref env version capability graph resolve config)
  @driver ~w(lifecycle order point export depend
             declare state resource nest trace apply error)

  def main do
    spec = Corpus.corpus()

    {failures, entries} =
      Enum.reduce(sections(), {[], 0}, fn {name, subjects}, {failures, entries} ->
        run_section(spec, name, subjects, failures, entries)
      end)

    failures = failures ++ coverage(spec, entries) ++ native() ++ surrogates() ++ pastrange() ++ pastbands() ++ nearest() ++ priorities() ++ numbers_written()
    report(failures, entries, length(sections()))
  end

  # Dispatch every group, and fail on a group the runner does not know - a
  # group silently not run is worse than a failure.
  defp run_section(spec, name, subjects, failures, entries) do
    groups = Corpus.section(spec, name)

    Enum.reduce(Enum.sort(Map.keys(groups)), {failures, entries}, fn group, {fs, n} ->
      case subject(subjects, group) do
        nil ->
          {fs ++ ["#{name}: corpus group with no subject: #{group}"], n}

        fun ->
          groups[group]
          |> Enum.with_index()
          |> Enum.reduce({fs, n}, fn {entry, i}, {fs, n} ->
            case Corpus.check(entry, fun) do
              nil -> {fs, n + 1}
              why -> {fs ++ ["#{name}/#{Corpus.label(group, i, entry)}: #{why}"], n + 1}
            end
          end)
      end
    end)
  end

  # A subject map is keyed by group name, except `config`, which picks by
  # group PREFIX because its two functions split the section cleanly.
  defp subject(subjects, group) when is_map(subjects), do: Map.get(subjects, group)
  defp subject(subjects, group) when is_function(subjects, 1), do: subjects.(group)

  defp sections do
    ref = &Types.get(&1, "in")
    args = fn e, i -> Enum.at(Types.get(e, "args") || [], i) end
    env = fn e -> Plugin.apply_env(Types.get(e, "in")) end
    rng = fn e -> Version.parse_range(Types.get(e, "in")) end
    cap = fn e -> Capability.resolve_capability(Types.get(e, "in")["req"],
                                                Types.get(e, "in")["candidates"]) end
    graph = fn e -> Graph.resolve_graph(Types.get(e, "in")) end
    drive = fn e -> Driver.drive(Types.get(e, "in")) end

    [
      {"ref",
       %{"parse" => &Plugin.parse_ref(ref.(&1)),
         "parsebad" => &Plugin.parse_ref(ref.(&1)),
         "format" => &Plugin.format_ref(args.(&1, 0), args.(&1, 1)),
         "formatbad" => &Plugin.format_ref(args.(&1, 0), args.(&1, 1)),
         "canon" => &Voxgig.Plugin.Ref.canon_ref(ref.(&1)),
         "name" => &Plugin.check_name(ref.(&1)),
         "tag" => &Plugin.check_tag(ref.(&1)),
         "bound" => &Plugin.check_name(ref.(&1)),
         "boundtag" => &Plugin.check_tag(ref.(&1))}},
      {"env",
       %{"option" => env, "value" => env, "toggle" => env,
         "profile" => env, "ambiguous" => env, "reserved" => env}},
      {"version",
       %{"range" => rng, "rangebad" => rng,
         "satisfies" => &Version.satisfies(Types.get(&1, "in")["version"],
                                           Types.get(&1, "in")["range"])}},
      {"capability", %{"match" => cap, "nested" => cap, "rank" => cap}},
      {"graph", %{"resolve" => graph, "blocked" => graph}},
      {"resolve",
       %{"candidates" => &Resolve.resolve_candidates(Types.get(&1, "in")["name"],
                                                     Types.get(&1, "in")["sources"]),
         "from" => &Resolve.resolve_from(ref.(&1))}},
      {"config",
       fn group ->
         cond do
           String.starts_with?(group, "norm") -> &Plugin.normalize_config(Types.get(&1, "in"))
           String.starts_with?(group, "opt") -> &Plugin.resolve_options(Types.get(&1, "in"))
           true -> nil
         end
       end}
    ] ++ Enum.map(@driver, fn name -> {name, fn _group -> drive end} end)
  end

  # EVERY CORPUS SECTION IS RUN. The per-section dispatch already fails on
  # a GROUP with no subject; this closes the level above, because a whole
  # SECTION the runner never mentions is a section silently not run.
  defp coverage(spec, entries) do
    primary = Types.get(spec, "primary") || %{}
    run = @pure ++ @driver
    missing = primary |> Map.keys() |> Enum.reject(&(&1 in run)) |> Enum.sort()
    extra = run |> Enum.reject(&Map.has_key?(primary, &1)) |> Enum.sort()

    []
    # The corpus metadata block is what turns on strict entry validation in
    # every runner, so a corpus that lost it must not silently downgrade
    # this port's checking.
    |> add(1 != Types.get(Types.get(spec, "PLUGIN") || %{}, "version"),
           "corpus PLUGIN.version must be 1")
    |> add([] != missing, "corpus sections no test runs: #{Enum.join(missing, ", ")}")
    |> add([] != extra, "tests name sections the corpus does not have: #{Enum.join(extra, ", ")}")
    # A floor, not a fixture: the corpus grows, and a run that suddenly
    # covers a fraction of it is the failure worth catching.
    |> add(entries < 400, "only #{entries} corpus entries reachable")
  end

  # The corpus is JSON, so it cannot hold a value that is not data. A
  # struct is a value: kept as given, never merged into (section 9.4).
  defp native do
    day = ~D[2026-01-01]
    uri = URI.parse("https://example.com/a")

    out =
      Plugin.resolve_options(%{
        "ref" => "acme",
        "hostdefaults" => %{"day" => %{"keep" => true}, "nest" => %{"a" => 1}, "conn" => uri},
        "doc" => %{
          "instance" => %{
            "acme" => %{"options" => %{"day" => day, "nest" => %{"uri" => uri}, "conn" => %{"a" => 1}}}
          }
        }
      })

    # The corpus cannot state a whole number that no double holds, and a
    # host's own document can. Two that one double holds tie.
    tied =
      Plugin.resolve_order([
        %{ref: "a", pos: 0, order: %{"band" => 9_007_199_254_740_993}},
        %{ref: "b", pos: 1, order: %{"band" => 9_007_199_254_740_992}}
      ])

    []
    |> add(day != out["day"], "native: a struct over a map is not kept as given")
    |> add(%{"a" => 1, "uri" => uri} != out["nest"], "native: maps no longer merge around a struct")
    |> add(%{"a" => 1} != out["conn"], "native: a map over a struct does not replace it")
    |> add(["a", "b"] != tied, "native: bands past 2^53 that one double holds order as #{inspect(tied)}")
  end

  # JSON libraries differ on a lone half, so the corpus holds none and the
  # reader is asked here.
  defp surrogates do
    cases = [
      {~S(\ud83d\ude00), "\u{1F600}"},
      {~S(\ud83d), "\uFFFD"},
      {~S(\ude00), "\uFFFD"},
      {~S(\ud83d\n), "\uFFFD\n"},
      {~S(\ud83d\u0041), "\uFFFDA"},
      {~S(\ud83dA), "\uFFFDA"},
      {~S(\ud83d\ud83d\ude00), "\uFFFD\u{1F600}"}
    ]

    Enum.reduce(cases, [], fn {escaped, want}, list ->
      text = ~s("#{escaped}")
      got = read(text)
      add(list, want != got, "json: #{text} is read as #{got}, want #{want}")
    end)
  end

  defp read(text) do
    Plugin.Json.parse(text)
  rescue
    ArgumentError -> "refused"
  end

  # No BEAM float is infinite, so the corpus cannot state what a number
  # past a double's range is here: an integer past every double.
  defp pastrange do
    top = 1.7976931348623157e308

    value = fn text ->
      out = Plugin.apply_env(%{"env" => %{"VOXGIG_PLUGIN_R_N" => text}, "refs" => ["r"]})
      out["options"]["r"]["n"]
    end

    above = fn v -> is_number(v) and v > top end
    below = fn v -> is_number(v) and v < -top end

    []
    |> add(not above.(value.("1e999")), "past range: 1e999 is not above every double")
    |> add(not below.(value.("-1e999")), "past range: -1e999 is not below every double")
    |> add(not above.(value.(String.duplicate("9", 400))), "past range: a long whole number is not above every double")
    |> add([true] != Enum.map(List.wrap(value.("[1E+400]")), above), "past range: a number in a list is not above every double")
    |> add("null" != Plugin.Json.encode(value.("1e999")), "past range: 1e999 is not written as null")
    |> add(1.7976931348623157e308 != value.("1.7976931348623157e308"), "past range: the largest double is not itself")
  end

  # Two whole bands past every double are both infinite to the canonical,
  # so they tie. The corpus states no number that large.
  defp pastbands do
    huge = Integer.pow(10, 400)
    vast = Integer.pow(10, 401)
    past = Integer.pow(2, 1024)

    order = fn first, second ->
      out =
        Driver.drive([
          %{"do" => "define", "name" => "probe"},
          %{"do" => "ready", "ref" => "probe$a", "order" => %{"band" => first}},
          %{"do" => "ready", "ref" => "probe$b", "order" => %{"band" => second}},
          %{"do" => "order", "point" => "p"}
        ])

      Enum.join(List.wrap(out["result"]), ",")
    end

    provider = fn ref, value, band ->
      %{"do" => "ready", "ref" => ref, "definition" => "provider",
        "options" => %{"point" => "v", "value" => value}, "order" => %{"band" => band}}
    end

    pick = fn first, second ->
      out =
        Driver.drive([
          %{"do" => "host", "points" => %{"v" => %{"kind" => "provider"}}},
          provider.("provider$a", "A", first),
          provider.("provider$b", "B", second),
          %{"do" => "provider", "point" => "v"}
        ])

      out["result"]
    end

    tied = "probe$a,probe$b"

    []
    |> add(tied != order.(vast, huge), "past bands: 10^401 and 10^400 order as #{order.(vast, huge)}")
    |> add(tied != order.(-huge, -vast), "past bands: -10^400 and -10^401 order as #{order.(-huge, -vast)}")
    |> add(tied != order.(huge, past), "past bands: 10^400 and 2^1024 order as #{order.(huge, past)}")
    |> add(tied != order.(-past, -huge), "past bands: -2^1024 and -10^400 order as #{order.(-past, -huge)}")
    |> add("probe$b,probe$a" != order.(huge, 1.7976931348623157e308), "past bands: 10^400 does not run after the greatest double")
    |> add("A" != pick.(huge, vast), "past bands: 10^400 and 10^401 pick #{inspect(pick.(huge, vast))}")
    |> add("A" != pick.(-vast, -huge), "past bands: -10^401 and -10^400 pick #{inspect(pick.(-vast, -huge))}")
    |> add("A" != pick.(past, huge), "past bands: 2^1024 and 10^400 pick #{inspect(pick.(past, huge))}")
    |> add("A" != pick.(huge, 1.7976931348623157e308), "past bands: 10^400 does not win over the greatest double")
  end

  # A whole number a host gives is read as the double nearest it, half to
  # even. The oracle rounds with integers and lays the double out in bits.
  defp nearest do
    picked = [
      Integer.pow(2, 64) + Integer.pow(2, 53) + Integer.pow(2, 11) + 1,
      Integer.pow(2, 64) + Integer.pow(2, 11) + 1,
      Integer.pow(2, 64) + Integer.pow(2, 63) + Integer.pow(2, 11) + 1,
      Integer.pow(2, 117) + Integer.pow(2, 64) + 1,
      Integer.pow(2, 63) + Integer.pow(2, 10) + 1,
      Integer.pow(2, 54) + 3,
      Integer.pow(2, 53) + 1,
      Integer.pow(2, 53) + 3,
      Integer.pow(2, 1024) - Integer.pow(2, 970) - 1
    ]

    spread =
      for bits <- 54..1023, step <- [-1, 0, 1] do
        shift = bits - 53
        head = Integer.pow(2, 52) + rem(bits * 2_654_435_761, Integer.pow(2, 52))
        head * Integer.pow(2, shift) + Integer.pow(2, shift - 1) + step
      end

    wrong =
      Enum.filter(picked ++ spread, fn n ->
        double = rounded(n)
        not (tied(n, double) and tied(-n, -double))
      end)

    # Halfway to 2^1024 rounds to it, which is past every double.
    edge = Integer.pow(2, 1024) - Integer.pow(2, 970)

    []
    |> add([] != wrong,
      "nearest: #{length(wrong)} whole numbers are not read as the double nearest, the first #{inspect(List.first(wrong))}")
    |> add(not (tied(edge, Integer.pow(2, 1024)) and tied(-edge, -Integer.pow(2, 1024))),
      "nearest: the whole number halfway to 2^1024 is not read as one past every double")
  end

  defp tied(first, second) do
    bands = fn a, b ->
      Plugin.resolve_order([
        %{ref: "a", pos: 0, order: %{"band" => a}},
        %{ref: "b", pos: 1, order: %{"band" => b}}
      ])
    end

    ["a", "b"] == bands.(first, second) and ["a", "b"] == bands.(second, first)
  end

  defp rounded(n) do
    shift = length(Integer.digits(n, 2)) - 53
    unit = Integer.pow(2, shift)
    head = div(n, unit)
    rest = rem(n, unit)
    half = div(unit, 2)
    up = rest > half or (rest == half and 1 == rem(head, 2))
    kept = if up, do: head + 1, else: head
    carried = kept == Integer.pow(2, 53)
    fraction = if carried, do: 0, else: kept - Integer.pow(2, 52)
    exponent = shift + 52 + 1023 + if(carried, do: 1, else: 0)
    <<double::float>> = <<0::1, exponent::11, fraction::52>>
    double
  end

  # A number is written as `JSON.stringify` writes it. The corpus cannot
  # state negative zero, and the port's reader gives no whole number past
  # 2^53, so both are tried here. No BEAM float is NaN or infinite: a whole
  # number past every double stands for an infinite one.
  defp numbers_written do
    tiny = 5.0e-324
    top = Integer.pow(2, 1024)

    cases = [
      {0.0, "0"}, {-0.0, "0"}, {0, "0"},
      {9_007_199_254_740_992.0, "9007199254740992"}, {9_007_199_254_740_994.0, "9007199254740994"},
      {9_223_372_036_854_775_808.0, "9223372036854776000"},
      {18_446_744_073_709_551_616.0, "18446744073709552000"},
      {1.0e21, "1e+21"}, {1.0e-7, "1e-7"}, {tiny, "5e-324"},
      {1.7976931348623157e308, "1.7976931348623157e+308"},
      {1.0e20, "100000000000000000000"}, {1.0e300, "1e+300"}, {1.0e-6, "0.000001"},
      {0.30000000000000004, "0.30000000000000004"}, {1.5, "1.5"}, {100.0, "100"}, {100, "100"},
      {123_456_789_012_345_680_000.0, "123456789012345680000"}, {1.0e16, "10000000000000000"},
      {999_999_999_999_999_900_000.0, "999999999999999900000"}, {1.0e22, "1e+22"}, {1.0e23, "1e+23"},
      {1.5e-10, "1.5e-10"}, {4.35, "4.35"}, {0.000001234, "0.000001234"}, {1.2345e-7, "1.2345e-7"},
      {3 * tiny, "1.5e-323"}, {2.2250738585072014e-308, "2.2250738585072014e-308"},
      {0.1, "0.1"}, {1.0 / 3.0, "0.3333333333333333"}, {5.0e-7, "5e-7"}, {12345.678, "12345.678"},
      # Whole numbers of elixir's own.
      {9_007_199_254_740_993, "9007199254740992"}, {9_007_199_254_740_995, "9007199254740996"},
      {1_152_921_504_606_846_977, "1152921504606847000"},
      {9_223_372_036_854_775_807, "9223372036854776000"},
      {18_446_744_073_709_551_615, "18446744073709552000"},
      {18_455_751_272_964_294_657, "18455751272964297000"},
      {Integer.pow(10, 21), "1e+21"}, {Integer.pow(10, 400), "null"},
      {top - Integer.pow(2, 971), "1.7976931348623157e+308"},
      {top - Integer.pow(2, 970) - 1, "1.7976931348623157e+308"},
      {top - Integer.pow(2, 970), "null"}, {top, "null"}
    ]

    signed = fn text -> if text in ["null", "0"], do: text, else: "-" <> text end

    pairs =
      for {value, text} <- cases, {given, want} <- [{value, text}, {-value, signed.(text)}] do
        got =
          try do
            Types.encode(given)
          rescue
            error -> "raised " <> inspect(error)
          end

        message = refused(given)
        head = "plugin/plugin_shape_invalid: invalid $MERGE directive at m: " <> want <> " ["

        [
          if(want != got, do: "number: #{want} is written as #{got}"),
          if(not String.starts_with?(message, head), do: "number: #{want} in a message: #{message}")
        ]
      end

    inside = Types.encode([1.0e300, -1.0e300, 2.0, 0.5, -0.0, %{"b" => -0.0, "a" => [9_007_199_254_740_993]}])
    want = "[1e+300,-1e+300,2,0.5,0,{\"a\":[9007199254740992],\"b\":0}]"
    nested = if want != inside, do: ["number: #{want} is written as #{inside}"], else: []

    Enum.reject(List.flatten(pairs), &is_nil/1) ++ nested
  end

  defp refused(value) do
    Plugin.resolve_options(%{"ref" => "r", "shape" => %{"m" => %{"$MERGE" => value}}})
    "no error"
  rescue
    error in Voxgig.Plugin.Error -> error.message
    error -> "raised " <> inspect(error)
  end

  # A priority JSON cannot state, so the corpus holds none of these. No
  # BEAM float is NaN or infinite, so an atom stands where another port
  # has a NaN: it is no number either, and reads as 0.
  defp priorities do
    huge = Integer.pow(10, 400)
    vast = Integer.pow(10, 401)
    whole = 9_007_199_254_740_992

    cases = [
      {"an atom then -1", "b a", [{"a", 0, :nan}, {"b", 1, -1}]},
      {"an atom then 1", "a b", [{"a", 0, :nan}, {"b", 1, 1}]},
      {"1 then an atom", "b a", [{"a", 0, 1}, {"b", 1, :nan}]},
      {"an atom twice", "a b", [{"b", 1, :nan}, {"a", 0, :high}]},
      {"an atom and none", "a b", [{"b", 1, :nan}, {"a", 0}]},
      {"1, an atom, -1", "c b a", [{"a", 0, 1}, {"b", 1, :nan}, {"c", 2, -1}]},
      {"a tuple among fractions", "d b c a", [{"a", 0, 0.5}, {"b", 1, {5}}, {"c", 2, 0}, {"d", 3, -0.5}]},
      {"0 then -0", "a b", [{"b", 1, -0.0}, {"a", 0, 0}]},
      {"-0 then 0", "a b", [{"b", 1, 0}, {"a", 0, -0.0}]},
      {"-0 among fractions", "d b c a", [{"a", 0, 0.5}, {"b", 1, -0.0}, {"c", 2, 0}, {"d", 3, -0.5}]},
      {"two that share a double", "a b", [{"b", 1, whole}, {"a", 0, whole + 1}]},
      {"two that share a double, the other way", "a b", [{"b", 1, whole + 1}, {"a", 0, whole}]},
      {"past a double, twice", "a b", [{"b", 1, huge}, {"a", 0, vast}]},
      {"below every double, twice", "a b", [{"b", 1, -vast}, {"a", 0, -huge}]},
      {"past a double, then the greatest", "b a", [{"a", 0, huge}, {"b", 1, 1.7976931348623157e308}]},
      {"the least double, then below every one", "b a", [{"a", 0, -1.7976931348623157e308}, {"b", 1, -huge}]}
    ]

    longs = [{96, 3, 250_013}, {40, 3, 14_902}, {128, 2, 563_670}, {200, 5, 2_007_400}]

    pairs =
      for {name, want, given} <- cases, got = ranked(given), want != got do
        "priority: #{name}: got #{got}, want #{want}"
      end

    lists =
      for {count, step, mark} <- longs, got = longrank(count, step), {true, mark} != got do
        "priority: #{count}, none at every #{step}: got #{inspect(got)}, want #{inspect({true, mark})}"
      end

    pairs ++ lists
  end

  defp ranked(given) do
    candidates =
      Enum.map(given, fn
        {ref, pos} -> %{"ref" => ref, "pos" => pos, "provides" => %{"name" => "s"}}
        {ref, pos, priority} -> %{"ref" => ref, "pos" => pos, "provides" => %{"name" => "s", "priority" => priority}}
      end)

    Capability.resolve_capability(%{"name" => "s"}, candidates) |> Enum.map_join(" ", & &1["ref"])
  rescue
    error -> "raised #{inspect(error)}"
  end

  # The want is worked out here, what is no number as 0 and then by place,
  # and the mark is the same sum in every port.
  defp longrank(count, step) do
    keys = for i <- 0..(count - 1), do: {if(0 == rem(i, step), do: 0, else: rem(i * 13, 40) - 20), i}
    given = for {key, i} <- keys, do: {"r#{i}", i, if(0 == rem(i, step), do: :nan, else: key)}
    want = keys |> Enum.sort() |> Enum.map(&elem(&1, 1))
    mark = want |> Enum.with_index(1) |> Enum.map(fn {pos, place} -> place * pos end) |> Enum.sum()
    {ranked(given) == Enum.map_join(want, " ", &"r#{&1}"), mark}
  end

  defp add(list, true, message), do: list ++ [message]
  defp add(list, false, _message), do: list

  defp report([], entries, sections) do
    IO.puts("elixir: #{entries} corpus entries across #{sections} sections, all pass")
    System.halt(0)
  end

  defp report(failures, entries, _sections) do
    Enum.each(failures, &IO.puts(:stderr, &1))
    IO.puts(:stderr, "\nelixir: #{length(failures)} failure(s) of #{entries} entries")
    System.halt(1)
  end
end

Run.main()
