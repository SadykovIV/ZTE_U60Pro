import { capabilityIds } from './capabilityIds'

export type CapabilityId = typeof capabilityIds[number]
const states = {
  observed: 'prerequisites_met',
  verified: 'prerequisites_met',
  no_sample: 'unknown',
  missing: 'blocked',
  unverified: 'unknown',
  unsupported: 'blocked',
  card_check: 'unknown',
  not_built: 'blocked',
} as const
type Reason = keyof typeof states
export type CapabilityState = typeof states[Reason]
export interface Capability {
  id: CapabilityId
  state: CapabilityState
  reason: Reason
}
export interface Snapshot {
  version: string
  features: Capability[]
}

const reading: Reason[] = ['observed', 'no_sample']
const component: Reason[] = ['verified', 'missing', 'unverified']
const reasons: Record<CapabilityId, Reason[]> = {
  memory: reading,
  battery: [...reading, 'missing'],
  firmware: reading,
  signal: reading,
  wan: reading,
  thermal: reading,
  vpn: component,
  ttl: component,
  launcher: [...component, 'unsupported'],
  esim: ['card_check', 'not_built'],
}

function record(value: unknown): value is Record<string, unknown> {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
}

// Never render agent-supplied descriptions, paths or arbitrary version text.
// A missing, duplicate or contradictory row invalidates the entire snapshot.
export function parseSnapshot(value: unknown): Snapshot | null {
  if (!record(value) || value.schema !== 1 || value.scope !== 'agent' ||
    typeof value.agent_version !== 'string' || value.agent_version.length > 48 ||
    !/^\d{1,5}\.\d{1,5}\.\d{1,5}(?:-[a-zA-Z0-9.-]+)?$/.test(value.agent_version) ||
    !Array.isArray(value.features) || value.features.length !== capabilityIds.length) return null
  const rows = new Map<CapabilityId, Capability>()
  for (const raw of value.features) {
    if (!record(raw)) return null
    const id = capabilityIds.find(key => key === raw.id)
    if (!id || rows.has(id)) return null
    const reason = reasons[id].find(key => key === raw.reason)
    if (!reason || states[reason] !== raw.state) return null
    rows.set(id, { id, reason, state: states[reason] })
  }
  return { version: value.agent_version, features: capabilityIds.map(id => rows.get(id)!) }
}
