"""Shared types. Deliberately small: the design's section 19 budget says
the library owns naming, configuration, lifecycle, ordering, binding and
teardown, and nothing else.

PYTHON IS THE OTHER HALF OF P4'S PROVING PAIR (section 18): "the closest
dynamic analogue that is not JavaScript". It raises where the canonical
raises and go returns, so the interesting differences here are not about
errors — they are about the places JavaScript's coercion rules and
Python's disagree, and `True == 1` is the first of them.
"""

import json


# Section 5.1's seven statuses, and no more. A port that adds an eighth is
# diverging. `loading` and `closing` are observable only from inside a
# callback or from another thread.
STATUSES = ['declared', 'loaded', 'pending', 'live', 'failed',
            'loading', 'closing']


# Section 12's detail fields, IN THIS FIXED ORDER.
#
# The order is part of the contract, not a formatting preference. An
# earlier draft named six fields while other sections promised
# diagnostics that had nowhere to go, which would have left each port
# inventing its own order and breaking message parity.
DETAIL_ORDER = [
    'host', 'ref', 'name', 'tag', 'point', 'key', 'capability',
    'range', 'version', 'match', 'candidates', 'cycle', 'holders',
    'refs', 'path', 'cause',
]


def numbertext(value):
    """A number as JSON.stringify writes it: the fewest digits that read
    back, plain from 1e-6 up to 1e21 and with an exponent outside that.
    NaN and the infinities are null, and a whole number is the double
    nearest it."""
    try:
        value = float(value)
    except OverflowError:
        return 'null'
    if value != value or value in (float('inf'), float('-inf')):
        return 'null'
    if 0 == value:
        return '0'

    # repr has those digits, laid out as 1e-07 and 1e+16.
    mantissa, _, exp = repr(abs(value)).partition('e')
    whole, _, frac = mantissa.partition('.')
    digits = (whole + frac).lstrip('0')
    point = len(whole) + int(exp or 0) - (len(whole + frac) - len(digits))
    digits = digits.rstrip('0')
    count = len(digits)
    sign = '-' if value < 0 else ''

    if count <= point <= 21:
        return sign + digits + '0' * (point - count)
    if 0 < point <= 21:
        return sign + digits[:point] + '.' + digits[point:]
    if -6 < point <= 0:
        return sign + '0.' + '0' * -point + digits
    head = digits[0] + ('.' + digits[1:] if 1 < count else '')
    return sign + head + ('e-' if point < 1 else 'e+') + str(abs(point - 1))


def _dumps(value):
    return json.dumps(value, separators=(',', ':'), ensure_ascii=False)


def isnumber(value):
    """`True` is an `int` to Python, and no number."""
    return isinstance(value, (int, float)) and not isinstance(value, bool)


def joined(value):
    """A value where text was wanted, as the canonical's `+` joins it into
    a message: a number as JavaScript's `String` writes it, which names
    NaN and an infinity, and any other value as Python writes it."""
    if not isnumber(value):
        return str(value)
    text = numbertext(value)
    if 'null' != text:
        return text
    if value != value:
        return 'NaN'
    return 'Infinity' if 0 < value else '-Infinity'


def compactjson(value, above=()):
    """JSON.stringify's output: compact, NOT ascii-escaped, and a number
    as `numbertext` writes it.

    `ensure_ascii=True` would render a non-ASCII value as `\\uXXXX` where
    every other port prints the character, which breaks section 12
    message parity on exactly the inputs least likely to be tested.

    Maps and lists are walked here so that each number is reached. Every
    other value is `json.dumps`'s to write, as is one that holds itself,
    which it refuses.
    """
    if isnumber(value):
        return numbertext(value)
    if not isinstance(value, (dict, list, tuple)) or id(value) in above:
        return _dumps(value)

    above = above + (id(value),)
    if isinstance(value, dict):
        # A key is written as `json.dumps` writes one.
        return '{' + ','.join(
            _dumps({key: 0})[1:-3] + ':' + compactjson(item, above)
            for key, item in value.items()) + '}'
    return '[' + ','.join(compactjson(item, above) for item in value) + ']'


def formaterror(code, text, details=None):
    """`plugin/<code>: <text> [<key>=<value> ...]`

    Values render as COMPACT JSON, so a value containing a space or a
    bracket cannot break the parse, and a list renders as a JSON array.
    The bracket is absent entirely when no field applies.
    """
    details = details or {}
    parts = []
    for key in DETAIL_ORDER:
        if key not in details:
            continue
        parts.append(key + '=' + compactjson(details[key]))
    tail = '' if 0 == len(parts) else ' [' + ' '.join(parts) + ']'
    return 'plugin/' + code + ': ' + text + tail


class PluginError(Exception):
    """Every error carries a section 12 code. Ports compare by CODE and
    never by message: wording is a port's own business, and pinning the
    words would make every translation a corpus change. The FORMAT,
    however, is pinned - a parseable message is what makes a log
    searchable across twenty languages."""

    def __init__(self, code, text, details=None):
        super().__init__(formaterror(code, text, details))
        self.code = code
        self.text = text
        self.details = details or {}


def fail(code, text, details=None):
    raise PluginError(code, text, details)


def codeof(err):
    """The section 12 code of an error, or '' for one this library did not
    raise. The corpus compares by code, so the driver needs one place
    that knows how to read it."""
    return getattr(err, 'code', '')
