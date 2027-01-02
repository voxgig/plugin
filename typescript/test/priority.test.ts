/* A priority JSON cannot state, so the corpus holds none of these. */

import { test } from 'node:test'
import * as Assert from 'node:assert'

import { resolvecapability } from '../dist/index'

type Given = [string, number, any?]

function rank(given: Given[]): string {
  const candidates = given.map(([ref, pos, priority]) => ({
    ref, pos, provides: undefined === priority ? { name: 's' } : { name: 's', priority },
  }))
  return resolvecapability({ name: 's' }, candidates).map((c) => c.ref).join(' ')
}

// Every step-th priority is NaN, in a list long enough for any sort. The
// want is worked out here, NaN as 0 and then by place, and `mark` is the
// same sum in every port, so that all of them hold one order.
function long(count: number, step: number) {
  const given: Given[] = []
  for (let i = 0; i < count; i++) {
    given.push(['r' + i, i, 0 === i % step ? NaN : ((i * 13) % 40) - 20])
  }
  const want = given
    .map(([, pos, priority]) => ({ pos, key: Number.isNaN(priority) ? 0 : priority }))
    .sort((a, b) => a.key - b.key || a.pos - b.pos)
    .map((c) => c.pos)
  return {
    same: rank(given) === want.map((pos) => 'r' + pos).join(' '),
    mark: want.reduce((sum, pos, place) => sum + (place + 1) * pos, 0),
  }
}

test('priority: NaN is none given, and any other number is itself', () => {
  const inf = Infinity
  const got = {
    'NaN then -1': rank([['a', 0, NaN], ['b', 1, -1]]),
    'NaN then 1': rank([['a', 0, NaN], ['b', 1, 1]]),
    '1 then NaN': rank([['a', 0, 1], ['b', 1, NaN]]),
    '-1 then NaN': rank([['a', 0, -1], ['b', 1, NaN]]),
    'NaN twice': rank([['b', 1, NaN], ['a', 0, NaN]]),
    'NaN and none': rank([['b', 1, NaN], ['a', 0]]),
    'none and NaN': rank([['b', 1], ['a', 0, NaN]]),
    '1, NaN, -1': rank([['a', 0, 1], ['b', 1, NaN], ['c', 2, -1]]),
    'infinite then 1e308': rank([['a', 0, inf], ['b', 1, 1e308]]),
    '1e308 then infinite': rank([['a', 0, 1e308], ['b', 1, inf]]),
    '-1e308 then -infinite': rank([['a', 0, -1e308], ['b', 1, -inf]]),
    '-infinite then -1e308': rank([['a', 0, -inf], ['b', 1, -1e308]]),
    'infinite twice': rank([['b', 1, inf], ['a', 0, inf]]),
    '-infinite twice': rank([['b', 1, -inf], ['a', 0, -inf]]),
    'infinite then -infinite': rank([['a', 0, inf], ['b', 1, -inf]]),
    '-infinite then infinite': rank([['a', 0, -inf], ['b', 1, inf]]),
    '0 then -0': rank([['b', 1, -0], ['a', 0, 0]]),
    '-0 then 0': rank([['b', 1, 0], ['a', 0, -0]]),
    '-0 among fractions': rank([['a', 0, 0.5], ['b', 1, -0], ['c', 2, 0], ['d', 3, -0.5]]),
    'a BigInt': rank([['a', 0, 0.5], ['b', 1, 5n], ['c', 2, 0], ['d', 3, -0.5]]),
    'a BigInt, the other way': rank([['a', 0, -0.5], ['b', 1, 0], ['c', 2, -5n], ['d', 3, 0.5]]),
    '96, every third NaN': long(96, 3),
    '40, every third NaN': long(40, 3),
    '128, every second NaN': long(128, 2),
    '200, every fifth NaN': long(200, 5),
  }

  Assert.deepStrictEqual(got, {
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
    'a BigInt': 'd b c a',
    'a BigInt, the other way': 'a b c d',
    '96, every third NaN': { same: true, mark: 250013 },
    '40, every third NaN': { same: true, mark: 14902 },
    '128, every second NaN': { same: true, mark: 563670 },
    '200, every fifth NaN': { same: true, mark: 2007400 },
  })
})
