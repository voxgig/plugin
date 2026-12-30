"""A band of NaN. JSON cannot state one, so the corpus holds none."""

import unittest

from voxgig_plugin import provider, resolve_order
from test.driver import drive


# One NaN object equals itself inside a tuple, so each use makes its own.
def nan():
    return float('nan')


def order(*given):
    bindings = []
    for ref, pos, *band in given:
        b = {'ref': ref, 'pos': pos}
        if band:
            b['order'] = {'band': band[0]}
        bindings.append(b)
    return ' '.join(resolve_order(bindings))


def pick(*given):
    bindings = [{'ref': ref, 'point': 'v', 'fn': None, 'band': band}
                for ref, band in given]
    out = provider(bindings, {'kind': 'provider'})
    return out['winner']['ref'] + ' over ' + ' '.join(out['shadowed'])


def hosted(bands, last):
    cmds = [{'do': 'host', 'points': {'v': {'kind': 'provider'}}}]
    for name, band in bands.items():
        cmds.append({'do': 'ready', 'ref': 'provider$' + name,
                     'definition': 'provider',
                     'options': {'point': 'v', 'value': name.upper()},
                     'order': {'band': band}})
    cmds.append({'do': last, 'point': 'v'})
    result = drive(cmds)['result']
    return ' '.join(result) if isinstance(result, list) else str(result)


class BandTest(unittest.TestCase):

    def test_nan_is_no_band(self):
        first = {'a': nan(), 'b': 1, 'c': 0}
        second = {'a': 1, 'b': nan(), 'c': 0}
        third = {'a': nan(), 'b': -1}
        got = {
            'order: 1 then NaN': order(('b', 1, 1), ('a', 0, nan())),
            'order: NaN twice': order(('b', 1, nan()), ('a', 0, nan())),
            'order: 1, NaN, 0': order(('a', 0, 1), ('b', 1, nan()), ('c', 2, 0)),
            'order: NaN twice and none': order(('b', 1, nan()), ('c', 2, nan()), ('a', 0)),
            'order: NaN then -1': order(('a', 0, nan()), ('b', 1, -1)),
            'pick: NaN twice': pick(('b', nan()), ('a', nan())),
            'pick: 1, NaN, 2': pick(('c', 1), ('a', nan()), ('b', 2)),
            'pick: -1 then NaN': pick(('b', -1), ('a', nan())),
            'host NaN, 1, 0: order': hosted(first, 'order'),
            'host NaN, 1, 0: provider': hosted(first, 'provider'),
            'host NaN, 1, 0: shadowed': hosted(first, 'shadowed'),
            'host 1, NaN, 0: order': hosted(second, 'order'),
            'host 1, NaN, 0: provider': hosted(second, 'provider'),
            'host 1, NaN, 0: shadowed': hosted(second, 'shadowed'),
            'host NaN, -1: order': hosted(third, 'order'),
            'host NaN, -1: provider': hosted(third, 'provider'),
            'host NaN, -1: shadowed': hosted(third, 'shadowed'),
        }
        self.maxDiff = None
        self.assertEqual({
            'order: 1 then NaN': 'a b',
            'order: NaN twice': 'a b',
            'order: 1, NaN, 0': 'b c a',
            'order: NaN twice and none': 'a b c',
            'order: NaN then -1': 'b a',
            'pick: NaN twice': 'a over b',
            'pick: 1, NaN, 2': 'b over c a',
            'pick: -1 then NaN': 'a over b',
            'host NaN, 1, 0: order': 'provider$a provider$c provider$b',
            'host NaN, 1, 0: provider': 'B',
            'host NaN, 1, 0: shadowed': 'provider$a provider$c',
            'host 1, NaN, 0: order': 'provider$b provider$c provider$a',
            'host 1, NaN, 0: provider': 'A',
            'host 1, NaN, 0: shadowed': 'provider$b provider$c',
            'host NaN, -1: order': 'provider$b provider$a',
            'host NaN, -1: provider': 'A',
            'host NaN, -1: shadowed': 'provider$b',
        }, got)


if __name__ == '__main__':
    unittest.main()
