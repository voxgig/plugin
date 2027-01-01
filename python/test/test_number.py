"""A number is written as JSON.stringify writes it. The corpus cannot state
NaN, an infinity or negative zero, and a whole number past 2^53 is Python's
own, so they are tried here."""

import unittest

from voxgig_plugin import PluginError, resolve_options
from voxgig_plugin.catalog import Catalog
from voxgig_plugin.ref import format_ref
from voxgig_plugin.types import compactjson, formaterror
from voxgig_plugin.version import parse_range, parse_version

TINY = 5e-324

WRITTEN = [
    (float('nan'), 'null'), (float('inf'), 'null'), (float('-inf'), 'null'),
    (0.0, '0'), (-0.0, '0'), (0, '0'),
    (9007199254740992.0, '9007199254740992'), (9007199254740994.0, '9007199254740994'),
    (9223372036854775808.0, '9223372036854776000'), (18446744073709551616.0, '18446744073709552000'),
    (1e21, '1e+21'), (1e-7, '1e-7'), (TINY, '5e-324'),
    (1.7976931348623157e308, '1.7976931348623157e+308'),
    (1e20, '100000000000000000000'), (1e300, '1e+300'), (1e-6, '0.000001'),
    (0.30000000000000004, '0.30000000000000004'), (1.5, '1.5'), (100.0, '100'), (100, '100'),
    (123456789012345680000.0, '123456789012345680000'), (1e16, '10000000000000000'),
    (999999999999999900000.0, '999999999999999900000'), (1e22, '1e+22'), (1e23, '1e+23'),
    (1.5e-10, '1.5e-10'), (4.35, '4.35'), (0.000001234, '0.000001234'), (1.2345e-7, '1.2345e-7'),
    (3 * TINY, '1.5e-323'), (2.2250738585072014e-308, '2.2250738585072014e-308'),
    (0.1, '0.1'), (1.0 / 3.0, '0.3333333333333333'), (5e-7, '5e-7'), (12345.678, '12345.678'),
    # Whole numbers of Python's own.
    (9007199254740993, '9007199254740992'), (9007199254740995, '9007199254740996'),
    (1152921504606846977, '1152921504606847000'), (9223372036854775807, '9223372036854776000'),
    (18446744073709551615, '18446744073709552000'), (10 ** 21, '1e+21'), (10 ** 400, 'null'),
    (2 ** 1024 - 2 ** 971, '1.7976931348623157e+308'),
    (2 ** 1024 - 2 ** 970 - 1, '1.7976931348623157e+308'),
    (2 ** 1024 - 2 ** 970, 'null'),
]


# JavaScript's `+` names NaN and an infinity where JSON.stringify writes
# null.
JOINED = [
    (1e21, '1e+21'), (1e-7, '1e-7'), (100.0, '100'), (100, '100'),
    (0.30000000000000004, '0.30000000000000004'),
    (123456789012345680000.0, '123456789012345680000'), (1e300, '1e+300'),
    (TINY, '5e-324'), (-2.5e-7, '-2.5e-7'), (-0.0, '0'),
    (9007199254740993, '9007199254740992'),
    (float('nan'), 'NaN'), (float('inf'), 'Infinity'), (float('-inf'), '-Infinity'),
    (10 ** 400, 'Infinity'), (-(10 ** 400), '-Infinity'),
]


def said(call):
    try:
        call()
    except PluginError as err:
        return str(err)
    return 'no error'


def refused(shape):
    try:
        resolve_options({'ref': 'r', 'shape': shape})
    except PluginError as err:
        return str(err)
    return 'no error'


def signed(text):
    return text if text in ('null', '0') else '-' + text


class NumberTest(unittest.TestCase):

    def test_a_number_is_written_as_the_canonical_writes_it(self):
        for value, text in WRITTEN:
            for given, want in ((value, text), (-value, signed(text))):
                with self.subTest(want=want, given=repr(given)):
                    self.assertEqual(want, compactjson(given))
                    self.assertEqual('plugin/x: t [match=' + want + ']', formaterror('x', 't', {'match': given}))
                    head = 'plugin/plugin_shape_invalid: invalid $MERGE directive at m: ' + want + ' ['
                    self.assertEqual(head, refused({'m': {'$MERGE': given}})[:len(head)])
                    deep = 'plugin/plugin_shape_invalid: invalid $MERGE deep at m: ' + want + ' ['
                    got = refused({'m': {'$MERGE': {'deep': given}}})
                    if 'no error' != got:
                        self.assertEqual(deep, got[:len(deep)])

    def test_a_number_where_text_is_wanted_is_joined_in_as_the_canonical_joins_it(self):
        for value, want in JOINED:
            for head, call in (
                ('plugin/plugin_bad_range: invalid range: ', lambda: parse_range(value)),
                ('plugin/plugin_bad_range: invalid version: ', lambda: parse_version(value)),
                ('plugin/plugin_bad_name: invalid plugin name: ', lambda: format_ref(value, '')),
                ('plugin/plugin_bad_tag: invalid plugin tag: ', lambda: format_ref('a', value)),
                ('plugin/plugin_definition_name: invalid definition name: ',
                 lambda: Catalog().add({'name': value})),
            ):
                with self.subTest(value=value, head=head):
                    got = said(call)
                    self.assertEqual(head + want, got.split(' [')[0])

    def test_numbers_inside_a_value_are_written(self):
        value = [1e300, -1e300, 2.0, 0.5, -0.0, float('nan'), float('inf'),
                 {'b': -0.0, 'a': (float('nan'), 9007199254740993)}, '<a&b>', None, True, 'é']
        self.assertEqual(
            '[1e+300,-1e+300,2,0.5,0,null,null,{"b":0,"a":[null,9007199254740992]},"<a&b>",null,true,"é"]',
            compactjson(value))

    def test_other_values_are_written_as_before(self):
        self.assertEqual('{}', compactjson({}))
        self.assertEqual('[]', compactjson([]))
        self.assertEqual('{"a":{"b":[]}}', compactjson({'a': {'b': []}}))
        self.assertEqual('{"2":"x","true":"y","null":"z","1.5":"w"}',
                         compactjson({2: 'x', True: 'y', None: 'z', 1.5: 'w'}))
        with self.assertRaises(TypeError):
            compactjson({'a': [object()]})
        with self.assertRaises(TypeError):
            compactjson({(1, 2): 'x'})
        held = []
        held.append({'again': held})
        with self.assertRaises(ValueError):
            compactjson(held)

    def test_what_is_no_number_in_a_directive_is_written_as_before(self):
        head = 'plugin/plugin_shape_invalid: invalid $MERGE directive at m: '
        self.assertEqual(head + 'True [', refused({'m': {'$MERGE': True}})[:len(head) + 6])
        self.assertEqual(head + '[1.0, 2] [', refused({'m': {'$MERGE': [1.0, 2]}})[:len(head) + 10])


if __name__ == '__main__':
    unittest.main()
