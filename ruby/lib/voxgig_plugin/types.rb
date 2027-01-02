# frozen_string_literal: true

# Shared types. Deliberately small: the design's section 19 budget says
# the library owns naming, configuration, lifecycle, ordering, binding
# and teardown, and nothing else.
#
# RUBY'S ONE STRUCTURAL HAZARD IS SORT STABILITY. Array#sort and
# #sort_by are NOT guaranteed stable, and the canonical leans on
# JavaScript's stable sort in three places. Every sort in this port goes
# through `Util.stable_sort_by`, which decorates with the original index.

require 'json'

module VoxgigPlugin
  # Section 5.1's seven statuses, and no more. A port that adds an eighth
  # is diverging. `loading` and `closing` are observable only from inside
  # a callback or from another thread.
  STATUSES = %w[declared loaded pending live failed loading closing].freeze

  # Section 12's detail fields, IN THIS FIXED ORDER.
  #
  # The order is part of the contract, not a formatting preference. An
  # earlier draft named six fields while other sections promised
  # diagnostics that had nowhere to go, which would have left each port
  # inventing its own order and breaking message parity.
  DETAIL_ORDER = %w[
    host ref name tag point key capability
    range version match candidates cycle holders
    refs path cause
  ].freeze

  # A number as JSON.stringify writes it: the fewest digits that read
  # back, plain from 1e-6 up to 1e21 and with an exponent outside that.
  # NaN and the infinities are null, and a whole number is the double
  # nearest it.
  def self.numbertext(value)
    value = value.to_f
    return 'null' if value.nan? || value.infinite?
    return '0' if value.zero?

    # Float#to_s has those digits, laid out as 1.0e-07 and 1.0e+16.
    mantissa, exp = value.abs.to_s.split('e')
    whole, frac = mantissa.split('.')
    all = whole + frac.to_s
    digits = all.sub(/\A0+/, '')
    point = whole.length + exp.to_i - (all.length - digits.length)
    digits = digits.sub(/0+\z/, '')
    count = digits.length
    sign = value.negative? ? '-' : ''

    return sign + digits + '0' * (point - count) if count <= point && point <= 21
    return sign + digits[0, point] + '.' + digits[point..] if point.positive? && point <= 21
    return sign + '0.' + '0' * -point + digits if point > -6 && point <= 0

    head = digits[0] + (count > 1 ? '.' + digits[1..] : '')
    sign + head + (point < 1 ? 'e-' : 'e+') + (point - 1).abs.to_s
  end

  # A value where text was wanted, as the canonical's `+` joins it into a
  # message: a number as JavaScript's `String` writes it, which names NaN
  # and an infinity, and any other value as ruby writes it.
  def self.joined(value)
    return value.to_s unless value.is_a?(Integer) || value.is_a?(Float)

    text = numbertext(value)
    return text unless 'null' == text

    float = value.to_f
    return 'NaN' if float.nan?

    float.positive? ? 'Infinity' : '-Infinity'
  end

  # Compact JSON, with a number as `numbertext` writes it. Maps and lists
  # are walked here so that each number is reached. Every other value is
  # JSON.generate's to write, as is one that holds itself, which it
  # refuses.
  def self.compactjson(value, above = {}.compare_by_identity)
    return numbertext(value) if value.is_a?(Integer) || value.is_a?(Float)
    return JSON.generate(value) if !(value.is_a?(Hash) || value.is_a?(Array)) || above.key?(value)

    above[value] = true
    text = if value.is_a?(Hash)
             '{' + value.map { |k, v| "#{JSON.generate(k.to_s)}:#{compactjson(v, above)}" }.join(',') + '}'
           else
             '[' + value.map { |v| compactjson(v, above) }.join(',') + ']'
           end
    above.delete(value)
    text
  end

  # `plugin/<code>: <text> [<key>=<value> ...]`
  #
  # Values render as COMPACT JSON, so a value containing a space or a
  # bracket cannot break the parse, and a list renders as a JSON array.
  # The bracket is absent entirely when no field applies.
  def self.formaterror(code, text, details = nil)
    details ||= {}
    parts = DETAIL_ORDER.filter_map do |k|
      next unless details.key?(k)

      "#{k}=#{compactjson(details[k])}"
    end
    tail = parts.empty? ? '' : " [#{parts.join(' ')}]"
    "plugin/#{code}: #{text}#{tail}"
  end

  # Every error carries a section 12 code. Ports compare by CODE and
  # never by message: wording is a port's own business, and pinning the
  # words would make every translation a corpus change. The FORMAT,
  # however, is pinned - a parseable message is what makes a log
  # searchable across twenty languages.
  class PluginError < StandardError
    attr_reader :code, :text, :details

    def initialize(code, text, details = nil)
      @code = code
      @text = text
      @details = details || {}
      super(VoxgigPlugin.formaterror(code, text, details))
    end
  end

  def self.fail_with(code, text, details = nil)
    raise PluginError.new(code, text, details)
  end

  # The section 12 code of an error, or '' for one this library did not
  # raise. The corpus compares by code, so the driver needs one place
  # that knows how to read it.
  def self.codeof(err)
    err.respond_to?(:code) ? err.code : ''
  end

  module Util
    # STABLE sort by a computed key. Ruby's own sort is not stable, and
    # the canonical's comparators fall through to a tie-break that
    # JavaScript's stable sort resolves by position - so an unstable
    # sort here diverges on nothing the corpus could name.
    def self.stable_sort_by(list)
      list.each_with_index.sort_by { |item, i| [yield(item), i] }.map(&:first)
    end

    def self.map?(value)
      value.is_a?(Hash)
    end

    def self.clone_value(value)
      case value
      when Array then value.map { |v| clone_value(v) }
      when Hash then value.each_with_object({}) { |(k, v), o| o[k] = clone_value(v) }
      else value
      end
    end
  end
end
