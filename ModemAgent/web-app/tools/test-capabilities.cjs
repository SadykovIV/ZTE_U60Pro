const test = require('node:test')
const assert = require('node:assert/strict')
const fs = require('node:fs')
const vm = require('node:vm')
const ts = require('typescript')

function load(name, deps = {}, globals = {}) {
  const exports = {}
  const source = fs.readFileSync(__dirname + '/../src/' + name, 'utf8')
  vm.runInNewContext(ts.transpileModule(source, { compilerOptions: {
    module: ts.ModuleKind.CommonJS, target: ts.ScriptTarget.ES2023, jsx: ts.JsxEmit.ReactJSX,
  } }).outputText, { exports, require: key => deps[key] ?? require(key), ...globals })
  return exports
}

const ids = load('data/capabilityIds.ts')
const { parseSnapshot } = load('data/capabilities.ts', { './capabilityIds': ids })
const fixture = () => ({
  scope: 'agent', schema: 1, agent_version: '2.14.0',
  features: [
    ...['memory', 'battery', 'firmware', 'signal', 'wan', 'thermal']
      .map(id => ({ id, state: 'prerequisites_met', reason: 'observed' })),
    { id: 'vpn', state: 'prerequisites_met', reason: 'verified' },
    { id: 'ttl', state: 'blocked', reason: 'missing' },
    { id: 'launcher', state: 'unknown', reason: 'unverified' },
    { id: 'esim', state: 'unknown', reason: 'card_check' },
  ],
})

test('normalizes agent results to catalog order and discards any private fields', () => {
  const input = fixture()
  input.features[2].imei = 'PRIVATE'
  input.features.reverse()
  const result = parseSnapshot(input)
  assert.equal(result.version, input.agent_version)
  assert.deepEqual([...result.features.map(f => f.id)], [...ids.capabilityIds])
  assert.equal(JSON.stringify(result).includes('PRIVATE'), false)
})

test('rejects unknown schemas, missing or duplicate rows, forged states and unsupported reason codes', () => {
  for (const change of [
    s => { s.schema++ }, s => { s.scope = 'desktop' }, s => { s.agent_version = 'private text' },
    s => { s.features.pop() }, s => { s.features[2] = s.features[0] },
    s => { s.features[1].reason = 'verified' }, s => { s.features[8].id = '__proto__' },
    s => { s.features[9].state = 'prerequisites_met' }, s => { s.features[0].reason = 'constructor' },
    s => { s.features[0] = null }, s => { s.features[1].state = 'unknown' },
  ]) {
    const input = fixture()
    change(input)
    assert.equal(parseSnapshot(input), null)
  }
  for (const value of [null, 1, [], {}, undefined]) assert.equal(parseSnapshot(value), null)
})

test('the capability request uses authenticated GET and propagates cancellation', async () => {
  const controller = new AbortController()
  let observed
  const client = load('data/client.ts', { '../i18n-core': { translate: s => s } }, {
    window: { location: { hostname: 'fixture.invalid' } }, sessionStorage: { getItem: () => 'fixture' },
    setTimeout, clearTimeout, AbortController,
    fetch: (url, opts) => new Promise((resolve, reject) => {
      observed = { url, ...opts }
      opts.signal.addEventListener('abort', () => reject(new Error('cancelled')))
    }),
  })
  const { api } = load('data/api.ts', { './client': client })
  const request = api.capabilities(controller.signal)
  assert.equal(observed.url, 'http://fixture.invalid:9090/api/capabilities')
  assert.equal(observed.method, 'GET')
  assert.equal(observed.body, undefined)
  assert.equal(observed.headers.Authorization, 'Bearer fixture')
  controller.abort()
  assert.equal(observed.signal.aborted, true)
  await assert.rejects(request, client.ApiError)
})

test('stale measurements only report stale sources and never a current alarm', () => {
  const { deriveAlerts } = load('app/HomeContext.tsx', {
    '../data/api': {}, '../data/poll': {}, '../i18n': { translate: value => value, formatNumber: String },
  })
  const data = { sources: { battery: { stale: true }, thermal: { stale: true } },
    battery: { percent: 2, temperature_c: 55, charging: false }, thermal: { cpu_temp_c: 92 } }
  assert.equal(deriveAlerts(data).length, 2)
  assert.equal(deriveAlerts(data).some(alert => alert.level === 'error'), false)
  assert.equal(deriveAlerts({ ...data, sources: {} }).filter(alert => alert.level === 'error').length, 3)
})

test('B31 telemetry and numeric strings agree with the agent temperature check', async () => {
  for (const [raw, expected] of [[39, 39], [' 39.5 ', 39.5], [0, 0], ['0x10'], [''], ['39C'], ['NaN'], [161], [null]]) {
    const { api } = load('data/api.ts', { './client': { get: async () => ({ thermal: { cpuss_temp: raw } }) } })
    assert.equal((await api.home()).thermal.cpu_temp_c, expected)
  }
})

test('USB status preserves guest selection and refuses an ambiguous network', async () => {
  const calls = []
  let status = { schema_version: 1, port: 'ecm0', network: 'guest', attached: false, can_enable: false, reason: 'vpn_wait' }
  const { api } = load('data/api.ts', { './client': {
    get: async path => { calls.push(path); return status },
  } })
  const cable = await api.cableGet()
  assert.equal(cable.network, 'guest')
  assert.equal(cable.attached, false)
  assert.deepEqual(calls, ['/api/router/cable'])
  status = { ...status, network: 'lan', attached: false, can_enable: true, reason: '' }
  assert.equal((await api.cableGet()).can_enable, true)
  status = { ...status, attached: true }
  await assert.rejects(api.cableGet(), /Invalid cable status/)
  status = { ...status, network: 'guest', port: 'eth0' }
  await assert.rejects(api.cableGet(), /Invalid cable status/)
  status = { ...status, port: 'ecm0', reason: 'vpn_off' }
  await assert.rejects(api.cableGet(), /Invalid cable status/)
  status = { ...status, network: 'invalid', attached: true, can_enable: true }
  await assert.rejects(api.cableGet(), /Invalid cable status/)
  status = { network: 'lan', attached: true, can_enable: 'false' }
  await assert.rejects(api.cableGet(), /Invalid cable status/)
})
