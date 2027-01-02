/* A number is written as JSON.stringify writes it. The corpus cannot state
 * NaN, an infinity or negative zero, so they are tried here. */

import { test } from 'node:test'
import * as Assert from 'node:assert'

import { PluginError, resolveoptions } from '../dist/index'

function refused(shape: any): string {
  try {
    resolveoptions({ ref: 'r', shape })
    return 'no error'
  } catch (err: any) {
    return err instanceof PluginError ? err.message : 'raised ' + String(err)
  }
}

const WRITTEN: [number, string][] = [
  [NaN, 'null'], [Infinity, 'null'], [0, '0'], [-0, '0'],
  [2 ** 53, '9007199254740992'], [2 ** 53 + 2, '9007199254740994'],
  [2 ** 63, '9223372036854776000'], [2 ** 64, '18446744073709552000'],
  [1e21, '1e+21'], [1e-7, '1e-7'], [Number.MIN_VALUE, '5e-324'],
  [Number.MAX_VALUE, '1.7976931348623157e+308'],
  [1e20, '100000000000000000000'], [1e300, '1e+300'], [1e-6, '0.000001'],
  [0.1 + 0.2, '0.30000000000000004'], [1.5, '1.5'], [100, '100'],
  [123456789012345680000, '123456789012345680000'], [1e16, '10000000000000000'],
  [999999999999999900000, '999999999999999900000'], [1e22, '1e+22'], [1e23, '1e+23'],
  [1.5e-10, '1.5e-10'], [4.35, '4.35'], [0.000001234, '0.000001234'],
  [1.2345e-7, '1.2345e-7'], [3 * Number.MIN_VALUE, '1.5e-323'],
  [2.2250738585072014e-308, '2.2250738585072014e-308'], [0.1, '0.1'],
  [1 / 3, '0.3333333333333333'], [5e-7, '5e-7'], [12345.678, '12345.678'],
]

test('number: written into a message as JSON.stringify writes it', () => {
  const miss: string[] = []
  for (const [value, text] of WRITTEN) {
    const signed = 'null' === text || '0' === text ? text : '-' + text
    for (const [given, want] of [[value, text], [-value, signed]] as [number, string][]) {
      const detail = new PluginError('x', 't', { match: given }).message
      if ('plugin/x: t [match=' + want + ']' !== detail) {
        miss.push(want + ' in a detail: ' + detail)
      }
      const message = refused({ m: { $MERGE: given } })
      if (!message.startsWith('plugin/plugin_shape_invalid: invalid $MERGE directive at m: ' + want + ' [')) {
        miss.push(want + ' in a message: ' + message)
      }
      const deep = refused({ m: { $MERGE: { deep: given } } })
      if ('no error' !== deep
        && !deep.startsWith('plugin/plugin_shape_invalid: invalid $MERGE deep at m: ' + want + ' [')) {
        miss.push(want + ' as a depth: ' + deep)
      }
    }
  }
  Assert.deepStrictEqual(miss, [])
})

test('number: written inside a value', () => {
  const inside = [1e300, -1e300, 2, 0.5, -0, NaN, { b: -0, a: [Infinity, 2 ** 53] }]
  const want = '[1e+300,-1e+300,2,0.5,0,null,{"b":0,"a":[null,9007199254740992]}]'
  Assert.deepStrictEqual({
    detail: new PluginError('x', 't', { match: inside }).message,
    message: refused({ m: { $MERGE: inside } }),
  }, {
    detail: 'plugin/x: t [match=' + want + ']',
    message: 'plugin/plugin_shape_invalid: invalid $MERGE directive at m: ' + want + ' [key="m"]',
  })
})
