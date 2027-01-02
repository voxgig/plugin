"""A priority JSON cannot state, so the corpus holds none of these."""

import unittest

from voxgig_plugin import resolve_capability


# One NaN object equals itself inside a tuple, so each use makes its own.
def nan():
    return float('nan')


def rank(*given):
    candidates = []
    for ref, pos, *priority in given:
        provides = {'name': 's'}
        if priority:
            provides['priority'] = priority[0]
        candidates.append({'ref': ref, 'pos': pos, 'provides': provides})
    return ' '.join(c['ref'] for c in resolve_capability({'name': 's'}, candidates))


def long(count, step):
    """Every step-th priority is NaN, in a list long enough for any sort.
    The want is worked out here, NaN as 0 and then by place, and the mark
    is the same sum in every port."""
    given, keys = [], []
    for i in range(count):
        key = (i * 13) % 40 - 20
        given.append(('r%d' % i, i, nan() if 0 == i % step else key))
        keys.append((0 if 0 == i % step else key, i))
    want = [pos for _, pos in sorted(keys)]
    mark = sum((place + 1) * pos for place, pos in enumerate(want))
    return rank(*given) == ' '.join('r%d' % pos for pos in want), mark


class PriorityTest(unittest.TestCase):

    def test_what_json_cannot_state(self):
        inf = float('inf')
        got = {
            'NaN then -1': rank(('a', 0, nan()), ('b', 1, -1)),
            'NaN then 1': rank(('a', 0, nan()), ('b', 1, 1)),
            '1 then NaN': rank(('a', 0, 1), ('b', 1, nan())),
            '-1 then NaN': rank(('a', 0, -1), ('b', 1, nan())),
            'NaN twice': rank(('b', 1, nan()), ('a', 0, nan())),
            'NaN and none': rank(('b', 1, nan()), ('a', 0)),
            'none and NaN': rank(('b', 1), ('a', 0, nan())),
            '1, NaN, -1': rank(('a', 0, 1), ('b', 1, nan()), ('c', 2, -1)),
            'infinite then 1e308': rank(('a', 0, inf), ('b', 1, 1e308)),
            '1e308 then infinite': rank(('a', 0, 1e308), ('b', 1, inf)),
            '-1e308 then -infinite': rank(('a', 0, -1e308), ('b', 1, -inf)),
            '-infinite then -1e308': rank(('a', 0, -inf), ('b', 1, -1e308)),
            'infinite twice': rank(('b', 1, inf), ('a', 0, inf)),
            '-infinite twice': rank(('b', 1, -inf), ('a', 0, -inf)),
            'infinite then -infinite': rank(('a', 0, inf), ('b', 1, -inf)),
            '-infinite then infinite': rank(('a', 0, -inf), ('b', 1, inf)),
            '0 then -0': rank(('b', 1, -0.0), ('a', 0, 0)),
            '-0 then 0': rank(('b', 1, 0), ('a', 0, -0.0)),
            '-0 among fractions': rank(('a', 0, 0.5), ('b', 1, -0.0), ('c', 2, 0), ('d', 3, -0.5)),
            # Python's own whole numbers, of any size.
            'two that share a double': rank(('b', 1, 2 ** 53), ('a', 0, 2 ** 53 + 1)),
            'two that share a double, the other way': rank(('b', 1, 2 ** 53 + 1), ('a', 0, 2 ** 53)),
            'past a double, twice': rank(('b', 1, 10 ** 400), ('a', 0, 10 ** 401)),
            'past a double, then 1e308': rank(('a', 0, 10 ** 400), ('b', 1, 1e308)),
            'below every double, then -1e308': rank(('a', 0, -1e308), ('b', 1, -10 ** 400)),
            '96, every third NaN': long(96, 3),
            '40, every third NaN': long(40, 3),
            '128, every second NaN': long(128, 2),
            '200, every fifth NaN': long(200, 5),
        }

        self.assertEqual(got, {
            'NaN then -1': 'b a',
            'NaN then 1': 'a b',
            '1 then NaN': 'b a',
            '-1 then NaN': 'a b',
            'NaN twice': 'a b',
            'NaN and none': 'a b',
            'none and NaN': 'a b',
            '1, NaN, -1': 'c b a',
            'infinite then 1e308': 'b a',
            '1e308 then infinite': 'a b',
            '-1e308 then -infinite': 'b a',
            '-infinite then -1e308': 'a b',
            'infinite twice': 'a b',
            '-infinite twice': 'a b',
            'infinite then -infinite': 'b a',
            '-infinite then infinite': 'a b',
            '0 then -0': 'a b',
            '-0 then 0': 'a b',
            '-0 among fractions': 'd b c a',
            'two that share a double': 'a b',
            'two that share a double, the other way': 'a b',
            'past a double, twice': 'a b',
            'past a double, then 1e308': 'b a',
            'below every double, then -1e308': 'b a',
            '96, every third NaN': (True, 250013),
            '40, every third NaN': (True, 14902),
            '128, every second NaN': (True, 563670),
            '200, every fifth NaN': (True, 2007400),
        })


if __name__ == '__main__':
    unittest.main()
