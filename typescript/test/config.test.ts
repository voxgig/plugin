/* `config` — normalization and the ten-level ladder. */

import { test } from 'node:test'
import * as Assert from 'node:assert'

import { section, check, label, Entry } from './corpus'
import { normalizeconfig, resolveoptions } from '../dist/index'

const groups = section('config')

function subjectfor(group: string): ((e: Entry) => any) | null {
  if (group.startsWith('norm')) return (e) => normalizeconfig(e.in)
  if (group.startsWith('opt')) return (e) => resolveoptions(e.in)
  return null
}

test('config: every group is dispatched', () => {
  const unknown = Object.keys(groups).filter((g) => !subjectfor(g))
  Assert.deepEqual(unknown, [], 'corpus groups with no subject: ' + unknown.join(', '))
})

for (const g of Object.keys(groups)) {
  test('config/' + g, () => {
    const subject = subjectfor(g)
    if (!subject) return
    const fails: string[] = []
    groups[g].forEach((e, i) => {
      const why = check(e, subject)
      if (why) fails.push(label(g, i, e) + ': ' + why)
    })
    Assert.deepEqual(fails, [], fails.join('\n'))
  })
}

// The corpus is JSON, so it cannot hold a value that is not data.
test('config: a value that is not a map or a list is kept as given', () => {
  class Agent { n = 1; hello(): string { return 'hi' } }
  const agent = new Agent()
  const when = new Date(0)
  const fn = (): number => 1
  const bare = Object.create(null)
  bare.x = 1
  const nest = { agent, b: bare }
  const out = resolveoptions({
    ref: 'acme',
    hostdefaults: { agent: { keep: true }, nest: { a: 1 }, conn: agent },
    doc: { instance: { acme: { options: { agent, when, fn, nest, conn: { a: 1 } } } } },
  })
  Assert.ok(agent === out.agent, 'an instance replaces a map below it')
  Assert.ok(when === out.when && fn === out.fn)
  Assert.ok(agent === out.nest.agent, 'an instance inside a merged map')
  Assert.strictEqual(out.nest.a, 1, 'maps still merge deeply')
  Assert.ok(nest !== out.nest && bare !== out.nest.b, 'maps are still copied')
  Assert.strictEqual(out.nest.b.x, 1, 'an object with no prototype is a map')
  Assert.deepStrictEqual(out.conn, { a: 1 }, 'a map replaces an instance below it')
  Assert.strictEqual(out.agent.hello(), 'hi')
})
