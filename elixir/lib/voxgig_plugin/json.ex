defmodule Voxgig.Plugin.Json do
  @moduledoc """
  The JSON parser, and the only one this port has.

  NO JASON, NO POISON (section 16). The library is allowed exactly one
  runtime dependency, `voxgig/struct`, which has no elixir port; everything
  else is the standard library. Parsing the corpus is a hundred and fifty
  lines, and a hundred and fifty lines is cheaper than a hex dependency
  every embedding host inherits - and it keeps this port free of a
  `mix.exs` deps list entirely.
  """

  alias Voxgig.Plugin.Types

  # Beyond this a double no longer holds every whole number.
  @exact 9_007_199_254_740_992

  @past Integer.pow(2, 1024)

  @doc "Parse a JSON document. Raises on malformed input."
  def parse(text) do
    {value, rest} = value(skipws(text))

    case skipws(rest) do
      "" -> value
      trailing -> raise ArgumentError, "trailing input: #{String.slice(trailing, 0, 20)}"
    end
  end

  defdelegate encode(value), to: Types

  defp skipws(<<c, rest::binary>>) when c in [?\s, ?\t, ?\n, ?\r], do: skipws(rest)
  defp skipws(text), do: text

  defp value("{" <> rest), do: map(skipws(rest), %{})
  defp value("[" <> rest), do: list(skipws(rest), [])
  defp value("\"" <> _ = text), do: string(text)
  defp value("true" <> rest), do: {true, rest}
  defp value("false" <> rest), do: {false, rest}
  defp value("null" <> rest), do: {nil, rest}
  defp value(text), do: number(text)

  defp map("}" <> rest, acc), do: {acc, rest}

  defp map(text, acc) do
    {key, rest} = string(skipws(text))

    rest =
      case skipws(rest) do
        ":" <> more -> more
        other -> raise ArgumentError, "expected ':' at #{String.slice(other, 0, 20)}"
      end

    {v, rest} = value(skipws(rest))

    case skipws(rest) do
      "," <> more -> map(skipws(more), Map.put(acc, key, v))
      "}" <> more -> {Map.put(acc, key, v), more}
      other -> raise ArgumentError, "expected ',' or '}' at #{String.slice(other, 0, 20)}"
    end
  end

  defp list("]" <> rest, acc), do: {Enum.reverse(acc), rest}

  defp list(text, acc) do
    {v, rest} = value(skipws(text))

    case skipws(rest) do
      "," <> more -> list(skipws(more), [v | acc])
      "]" <> more -> {Enum.reverse([v | acc]), more}
      other -> raise ArgumentError, "expected ',' or ']' at #{String.slice(other, 0, 20)}"
    end
  end

  defp string("\"" <> rest), do: chars(rest, [])
  defp string(other), do: raise(ArgumentError, "expected a string at #{String.slice(other, 0, 20)}")

  defp chars("\"" <> rest, acc), do: {acc |> Enum.reverse() |> IO.iodata_to_binary(), rest}
  defp chars("\\\"" <> rest, acc), do: chars(rest, ["\"" | acc])
  defp chars("\\\\" <> rest, acc), do: chars(rest, ["\\" | acc])
  defp chars("\\/" <> rest, acc), do: chars(rest, ["/" | acc])
  defp chars("\\b" <> rest, acc), do: chars(rest, ["\b" | acc])
  defp chars("\\f" <> rest, acc), do: chars(rest, ["\f" | acc])
  defp chars("\\n" <> rest, acc), do: chars(rest, ["\n" | acc])
  defp chars("\\r" <> rest, acc), do: chars(rest, ["\r" | acc])
  defp chars("\\t" <> rest, acc), do: chars(rest, ["\t" | acc])

  defp chars("\\u" <> <<hex::binary-size(4), rest::binary>>, acc) do
    code = String.to_integer(hex, 16)

    # A high surrogate joins the low one escaped after it; a half on its
    # own is U+FFFD.
    case {code, rest} do
      {c, "\\u" <> <<low::binary-size(4), more::binary>>} when c >= 0xD800 and c < 0xDC00 ->
        lowcode = String.to_integer(low, 16)

        if lowcode >= 0xDC00 and lowcode < 0xE000 do
          joined = 0x10000 + (c - 0xD800) * 0x400 + (lowcode - 0xDC00)
          chars(more, [<<joined::utf8>> | acc])
        else
          chars(rest, [<<0xFFFD::utf8>> | acc])
        end

      {c, _} when c >= 0xD800 and c < 0xE000 ->
        chars(rest, [<<0xFFFD::utf8>> | acc])

      _ ->
        chars(rest, [<<code::utf8>> | acc])
    end
  end

  defp chars(<<c::utf8, rest::binary>>, acc), do: chars(rest, [<<c::utf8>> | acc])
  defp chars("", _), do: raise(ArgumentError, "unterminated string")

  # JSON's number and nothing wider: String.to_integer takes 01 and +1, and
  # String.to_float wants a fraction before an exponent.
  defp number(text) do
    {sign, rest} =
      case text do
        "-" <> rest -> {"-", rest}
        _ -> {"", text}
      end

    {int, rest} =
      case rest do
        "0" <> rest -> {"0", rest}
        _ -> digits(rest, "")
      end

    if "" == int do
      raise ArgumentError, "unexpected input at #{String.slice(text, 0, 20)}"
    end

    {frac, rest} = fraction(rest)
    {exp, rest} = exponent(rest)

    if "" == frac and "" == exp do
      {whole(sign <> int), rest}
    else
      frac = if "" == frac, do: "0", else: frac
      {double(sign <> int <> "." <> frac <> exp), rest}
    end
  end

  # `JSON.parse` reads every number as a double, so a whole number an
  # integer would keep exactly is rounded as one.
  defp whole(text) do
    n = String.to_integer(text)
    if abs(n) > @exact, do: double(text <> ".0"), else: n
  end

  # No BEAM float is infinite, so a number past a double's range is an
  # integer past every double.
  defp double(text) do
    String.to_float(text)
  rescue
    ArgumentError -> if String.starts_with?(text, "-"), do: -@past, else: @past
  end

  defp digits(<<c, rest::binary>>, acc) when c in ?0..?9, do: digits(rest, acc <> <<c>>)
  defp digits(text, acc), do: {acc, text}

  defp fraction("." <> rest = text) do
    case digits(rest, "") do
      {"", _} -> {"", text}
      found -> found
    end
  end

  defp fraction(text), do: {"", text}

  defp exponent(<<e, rest::binary>> = text) when e in [?e, ?E] do
    {sign, rest} =
      case rest do
        <<s, rest::binary>> when s in [?+, ?-] -> {<<s>>, rest}
        _ -> {"", rest}
      end

    case digits(rest, "") do
      {"", _} -> {"", text}
      {exp, rest} -> {"e" <> sign <> exp, rest}
    end
  end

  defp exponent(text), do: {"", text}
end
