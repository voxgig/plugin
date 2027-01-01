/* A band of NaN. JSON cannot state one, so the corpus holds none. */

import { test } from 'node:test'
import * as Assert from 'node:assert'

import { drive, Cmd } from './driver'
import { resolveorder, provider } from '../dist/index'
import type { Binding, Bound } from '../dist/index'

type Given = [string, number, number?]

function order(given: Given[]): string {
  const bindings: Binding[] = given.map(([ref, pos, band]) =>
    undefined === band ? { ref, pos } : { ref, pos, order: { band } })
  return resolveorder(bindings).join(' ')
}

function pick(given: [string, number][]): string {
  const bindings: Bound[] = given.map(([ref, band]) => ({ ref, point: 'v', fn: null, band }))
  const out = provider(bindings, { kind: 'provider' })
  return (out.winner as Bound).ref + ' over ' + out.shadowed.join(' ')
}

function hosted(bands: { [name: string]: number }, last: string): string {
  const cmds: Cmd[] = [{ do: 'host', points: { v: { kind: 'provider' } } }]
  for (const name of Object.keys(bands)) {
    cmds.push({
      do: 'ready', ref: 'provider$' + name, definition: 'provider',
      options: { point: 'v', value: name.toUpperCase() }, order: { band: bands[name] },
    })
  }
  cmds.push({ do: last, point: 'v' })
  const result = drive(cmds).result
  return Array.isArray(result) ? result.join(' ') : String(result)
}

test('band: NaN is no band, and reads as 0', () => {
  const got: { [name: string]: string } = {
    'order: 1 then NaN': order([['b', 1, 1], ['a', 0, NaN]]),
    'order: NaN twice': order([['b', 1, NaN], ['a', 0, NaN]]),
    'order: 1, NaN, 0': order([['a', 0, 1], ['b', 1, NaN], ['c', 2, 0]]),
    'order: NaN twice and none': order([['b', 1, NaN], ['c', 2, NaN], ['a', 0]]),
    'order: NaN then -1': order([['a', 0, NaN], ['b', 1, -1]]),
    'pick: NaN twice': pick([['b', NaN], ['a', NaN]]),
    'pick: 1, NaN, 2': pick([['c', 1], ['a', NaN], ['b', 2]]),
    'pick: -1 then NaN': pick([['b', -1], ['a', NaN]]),
    'host NaN, 1, 0: order': hosted({ a: NaN, b: 1, c: 0 }, 'order'),
    'host NaN, 1, 0: provider': hosted({ a: NaN, b: 1, c: 0 }, 'provider'),
    'host NaN, 1, 0: shadowed': hosted({ a: NaN, b: 1, c: 0 }, 'shadowed'),
    'host 1, NaN, 0: order': hosted({ a: 1, b: NaN, c: 0 }, 'order'),
    'host 1, NaN, 0: provider': hosted({ a: 1, b: NaN, c: 0 }, 'provider'),
    'host 1, NaN, 0: shadowed': hosted({ a: 1, b: NaN, c: 0 }, 'shadowed'),
    'host NaN, -1: order': hosted({ a: NaN, b: -1 }, 'order'),
    'host NaN, -1: provider': hosted({ a: NaN, b: -1 }, 'provider'),
    'host NaN, -1: shadowed': hosted({ a: NaN, b: -1 }, 'shadowed'),
  }

  Assert.deepStrictEqual(got, {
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
  })
})
