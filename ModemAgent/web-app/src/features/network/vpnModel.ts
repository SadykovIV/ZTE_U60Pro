export type ImportSummary = { added: number; updated: number; removed: number; duplicates: number; retained_active: number; skipped: { index: number; code: string }[] }

type CatalogStatus = {
  profiles: { id: string; subscription_id?: string }[]
  subscriptions?: { id: string }[]
  active_profile?: string
  enabled?: boolean
}
export function deletionConfirmed(before: CatalogStatus, after: CatalogStatus, ids: string[], subscription?: string) {
  const removed = new Set(subscription === undefined ? ids : before.profiles.filter(p => p.subscription_id === subscription).map(p => p.id))
  const remaining = new Set(before.profiles.filter(p => !removed.has(p.id)).map(p => p.id))
  const stopped = removed.has(before.active_profile ?? '')
  return Array.isArray(after.profiles) && after.profiles.length === remaining.size && after.profiles.every(p => remaining.delete(p.id)) &&
    (!subscription || (Array.isArray(after.subscriptions) && !after.subscriptions.some(s => s.id === subscription))) &&
    after.active_profile === (stopped ? '' : before.active_profile) && after.enabled === (stopped ? false : before.enabled)
}

export function protocolLabel(protocol = 'vless'): string {
  return ({ vless: 'VLESS', hysteria2: 'HY2', wireguard: 'WireGuard', amneziawg2: 'AWG 2', amneziawg3: 'AWG 3', 'amneziawg3.1': 'AWG 3.1', ikev2: 'IKEv2 / IPsec' } as Record<string, string>)[protocol] ?? protocol
}

export type Ikev2Draft = { id?: string; name: string; server: string; server_id: string; username: string; password: string; ca_certificate: string; dns: string }
export const IKEV2_ROUTING = 'Private networks (10.0.0.0/8, 172.16.0.0/12 and 192.168.0.0/16) use IKEv2. Public internet uses the mobile connection. Private traffic is blocked if the tunnel is unavailable.'
export const IKEV2_DNS_HINT = 'The profile DNS server is reached through VPN. Without the tunnel, websites may not open by name even when the mobile connection works.'
export function emptyIkev2Draft(): Ikev2Draft {
  return { name: 'UserGate', server: '', server_id: '', username: '', password: '', ca_certificate: '', dns: '10.0.2.1' }
}
export function ikev2Draft(profile: { id: string; name: string; proxy: Record<string, unknown> }): Ikev2Draft {
  const text = (key: string) => typeof profile.proxy[key] === 'string' ? profile.proxy[key] as string : ''
  return { id: profile.id, name: profile.name, server: text('server'), server_id: text('server_id'), username: text('username'), password: '', ca_certificate: text('ca_certificate'), dns: text('dns') || '10.0.2.1' }
}
export function ikev2Request(draft: Ikev2Draft): Record<string, unknown> {
  return { action: 'save_ikev2', ...(draft.id ? { id: draft.id } : {}), name: draft.name.trim(), ikev2: {
    server: draft.server.trim(), server_id: draft.server_id.trim() || draft.server.trim(), username: draft.username.trim(),
    ...(draft.password ? { password: draft.password } : {}), ca_certificate: draft.ca_certificate.trim(), dns: draft.dns.trim(),
  } }
}
export function ikev2Validation(draft: Ikev2Draft): string | undefined {
  const bytes = (value: string) => new TextEncoder().encode(value).length
  const plain = (value: string, max: number) => value.length > 0 && bytes(value) <= max && Array.from(value).every(char => { const code = char.codePointAt(0)!; return code > 31 && (code < 127 || code > 159) })
  if (!plain(draft.name.trim(), 256) || Array.from(draft.name.trim()).length > 64) return 'Use a name of 1 to 64 characters without line breaks.'
  if (!plain(draft.server.trim(), 253) || /[\s/\\:@]/.test(draft.server.trim())) return 'Enter the VPN server hostname or IPv4 address without a URL or port.'
  if (!plain(draft.server_id.trim() || draft.server.trim(), 253)) return 'Enter the server identity from its certificate.'
  if (!plain(draft.username.trim(), 253)) return 'Enter your IKEv2 username without line breaks.'
  if ((!draft.id || draft.password) && !plain(draft.password, 1024)) return 'Enter your IKEv2 password without line breaks.'
  if (bytes(draft.ca_certificate) > 65536 || !/^-----BEGIN CERTIFICATE-----\s+[A-Za-z0-9+/=\s]+-----END CERTIFICATE-----\s*$/.test(draft.ca_certificate.trim())) return 'Paste or open one CA certificate in PEM format, no larger than 64 KiB.'
  const octets = draft.dns.trim().split('.')
  if (octets.length !== 4 || octets.some(value => !/^(0|[1-9]\d{0,2})$/.test(value) || Number(value) > 255)) return 'Enter a valid IPv4 DNS server address.'
  const [first, second] = octets.map(Number)
  if (!(first === 10 || (first === 172 && second >= 16 && second <= 31) || (first === 192 && second === 168))) return 'The VPN DNS server must be in 10.0.0.0/8, 172.16.0.0/12 or 192.168.0.0/16.'
  if (first === 192 && second === 168 && Number(octets[2]) === 50) return 'The VPN DNS server must be outside the modem’s 192.168.50.0/24 subnet.'
  return undefined
}

export function profileImport(input: string, name: string): Record<string, unknown> {
  const first = input.replace(/^\uFEFF/, '').split('\n').map(line => line.split('#')[0].trim()).find(Boolean)
  return { ...(first?.toLowerCase() === '[interface]' ? { action: 'import_config', config: input } : { action: 'import', uri: input.trim() }), ...(name.trim() ? { name: name.trim() } : {}) }
}

export function warningText(code: string): string | undefined {
  if (code === 'VPN_SPX_PRESERVED') return 'The spx parameter is preserved in the source link but is not used by this VPN core.'
  if (code === 'VPN_INSECURE_TLS') return 'The link disables TLS certificate verification.'
  if (code === 'VPN_IPV6_GUEST_DISABLED') return 'The VPN Wi-Fi network uses IPv4. IPv6 tunnel settings are preserved.'
  return undefined
}

export function activationConfirmed(status: { active_profile?: string; profiles?: { id: string; active: boolean; update_available?: boolean }[] }, id: unknown): boolean {
  return status?.active_profile === id && Array.isArray(status.profiles) && status.profiles.some(profile => profile.id === id && profile.active && profile.update_available !== true)
}

export type SubscriptionUpdate = { id: string; name: string; ok: boolean; code?: string; import?: ImportSummary }

// Snapshot IDs before starting: every saved feed is attempted once, in order.
// The caller owns its busy state and maps errors to public, fixed messages.
export async function updateSubscriptionsSequentially(
  subscriptions: { id: string; name: string }[],
  update: (id: string) => Promise<ImportSummary | undefined>,
  errorCode: (error: unknown) => string,
  progress: (results: SubscriptionUpdate[]) => void,
): Promise<SubscriptionUpdate[]> {
  const selected = subscriptions.map(({ id, name }) => ({ id, name }))
  const results: SubscriptionUpdate[] = []
  for (const subscription of selected) {
    try { results.push({ ...subscription, ok: true, import: await update(subscription.id) }) }
    catch (error) { results.push({ ...subscription, ok: false, code: errorCode(error) }) }
    progress([...results])
  }
  return results
}

export type Profile = {
  id: string
  name: string
  transport: string
  warnings: string[]
  active: boolean
  protocol?: string
  subscription_id?: string
  update_available?: boolean
  removed_from_subscription?: boolean
}
export type Subscription = { id: string; name: string; host: string; updated_at: string | number; profile_count: number }
export type PresetMode = 'manual' | 'ordered' | 'fastest'
export type Preset = {
  id: string
  name: string
  include: string[]
  exclude: string[]
  mode: PresetMode
  order: string[]
  test_url: string
  interval: number
  active?: boolean
  applied?: boolean
  candidate_count?: number
  candidate_limit?: number
  selected_profile?: string
  selected_name?: string
  delay_ms?: number | null
}
export type PresetPingResult = { id: string; name: string; ok: boolean; delay_ms: number; code: string }
export type PresetPing = { preset_id: string; at: number; test_url: string; results: PresetPingResult[] }
export type Status = {
  schema_version: number
  installed: boolean
  profile_deletion_supported?: boolean
  enabled?: boolean
  core_running?: boolean
  ikev2_connected?: boolean
  ikev2_state?: 'waiting' | 'connected' | 'disconnected'
  configured?: boolean
  network_ok?: boolean
  ssid?: string
  active_profile?: string
  active_preset?: string
  recovery_pending?: boolean
  screen?: { installed?: boolean; integrated?: boolean; active: boolean; ready: boolean; last_error?: string }
  profiles: Profile[]
  presets?: Preset[]
  preset_ping?: PresetPing | null
  subscriptions?: Subscription[]
  last_import?: ImportSummary
}

export const PRESET_CANDIDATE_LIMIT = 64

function presetTerms(values: string[]): string[] {
  return [...new Set(values.map(value => value.trim().toLowerCase()).filter(Boolean))]
}

/** Mirrors the controller: name substring, include OR, exclude wins, IKEv2 excluded. */
export function matchesPreset(profile: Pick<Profile, 'name' | 'protocol'>, include: string[], exclude: string[]): boolean {
  if (profile.protocol === 'ikev2') return false
  const name = profile.name.toLowerCase()
  if (presetTerms(exclude).some(term => name.includes(term))) return false
  const included = presetTerms(include)
  return included.length === 0 || included.some(term => name.includes(term))
}

export function presetCandidates(
  profiles: Profile[],
  preset: Pick<Preset, 'include' | 'exclude' | 'order'>,
  limit = PRESET_CANDIDATE_LIMIT,
) {
  const matched = profiles
    .filter(profile => matchesPreset(profile, preset.include, preset.exclude))
    .sort((left, right) => left.name.toLowerCase().localeCompare(right.name.toLowerCase()))
  const ordered: Profile[] = []
  for (const id of preset.order) {
    const profile = matched.find(item => item.id === id)
    if (profile && !ordered.some(item => item.id === id) && ordered.length < limit) ordered.push(profile)
  }
  for (const profile of matched) {
    if (ordered.length >= limit) break
    if (!ordered.some(item => item.id === profile.id)) ordered.push(profile)
  }
  return { profiles: ordered, ids: ordered.map(profile => profile.id), total: matched.length, tooMany: matched.length > limit }
}

/** Candidate ids with the saved custom order first and the remaining names after it. */
export function presetOrder(order: string[], candidates: Profile[]): string[] {
  const ids = candidates.map(profile => profile.id)
  return [...order.filter(id => ids.includes(id)), ...ids.filter(id => !order.includes(id))]
}

export function presetModeLabel(mode: PresetMode): string {
  return ({ manual: 'Manual', ordered: 'Ordered failover', fastest: 'Fastest' } as Record<PresetMode, string>)[mode]
}

const COUNTRY_FLAGS: Record<string, { ru: string; en: string }> = {
  '🇨🇳': { ru: 'Китай', en: 'China' },
  '🇭🇰': { ru: 'Гонконг', en: 'Hong Kong' },
  '🇸🇬': { ru: 'Сингапур', en: 'Singapore' },
  '🇯🇵': { ru: 'Япония', en: 'Japan' },
  '🇰🇷': { ru: 'Корея', en: 'Korea' },
  '🇹🇼': { ru: 'Тайвань', en: 'Taiwan' },
  '🇺🇸': { ru: 'США', en: 'United States' },
  '🇨🇦': { ru: 'Канада', en: 'Canada' },
  '🇬🇧': { ru: 'Великобритания', en: 'United Kingdom' },
  '🇩🇪': { ru: 'Германия', en: 'Germany' },
  '🇫🇷': { ru: 'Франция', en: 'France' },
  '🇳🇱': { ru: 'Нидерланды', en: 'Netherlands' },
  '🇨🇭': { ru: 'Швейцария', en: 'Switzerland' },
  '🇸🇪': { ru: 'Швеция', en: 'Sweden' },
  '🇫🇮': { ru: 'Финляндия', en: 'Finland' },
  '🇵🇱': { ru: 'Польша', en: 'Poland' },
  '🇦🇹': { ru: 'Австрия', en: 'Austria' },
  '🇨🇿': { ru: 'Чехия', en: 'Czechia' },
  '🇮🇹': { ru: 'Италия', en: 'Italy' },
  '🇪🇸': { ru: 'Испания', en: 'Spain' },
  '🇷🇴': { ru: 'Румыния', en: 'Romania' },
  '🇱🇹': { ru: 'Литва', en: 'Lithuania' },
  '🇱🇻': { ru: 'Латвия', en: 'Latvia' },
  '🇪🇪': { ru: 'Эстония', en: 'Estonia' },
  '🇺🇦': { ru: 'Украина', en: 'Ukraine' },
  '🇰🇿': { ru: 'Казахстан', en: 'Kazakhstan' },
  '🇦🇲': { ru: 'Армения', en: 'Armenia' },
  '🇬🇪': { ru: 'Грузия', en: 'Georgia' },
  '🇮🇱': { ru: 'Израиль', en: 'Israel' },
  '🇹🇷': { ru: 'Турция', en: 'Turkey' },
  '🇦🇪': { ru: 'ОАЭ', en: 'United Arab Emirates' },
  '🇮🇳': { ru: 'Индия', en: 'India' },
  '🇻🇳': { ru: 'Вьетнам', en: 'Vietnam' },
  '🇹🇭': { ru: 'Таиланд', en: 'Thailand' },
  '🇲🇾': { ru: 'Малайзия', en: 'Malaysia' },
  '🇮🇩': { ru: 'Индонезия', en: 'Indonesia' },
  '🇵🇭': { ru: 'Филиппины', en: 'Philippines' },
  '🇦🇺': { ru: 'Австралия', en: 'Australia' },
  '🇧🇷': { ru: 'Бразилия', en: 'Brazil' },
  '🇲🇽': { ru: 'Мексика', en: 'Mexico' },
  '🇦🇷': { ru: 'Аргентина', en: 'Argentina' },
  '🇿🇦': { ru: 'ЮАР', en: 'South Africa' },
}

/** The first regional-indicator flag in a profile name, if the provider included one. */
export function flagOf(name: string): string | undefined {
  return name.match(/[\u{1F1E6}-\u{1F1FF}]{2}/u)?.[0]
}

export function countryName(flag: string, locale: 'ru' | 'en' = 'ru'): string {
  return COUNTRY_FLAGS[flag]?.[locale] ?? flag
}

/** Two regional indicators decode to the ISO 3166 alpha-2 country code. */
export function countryCode(flag: string): string {
  const points = [...flag].map(char => char.codePointAt(0) ?? 0)
  if (points.length !== 2 || points.some(point => point < 0x1F1E6 || point > 0x1F1FF)) return ''
  return points.map(point => String.fromCharCode(65 + point - 0x1F1E6)).join('')
}

/** Country flags are not rendered by every platform font; show a code badge instead. */
export function stripFlag(name: string): string {
  const flag = flagOf(name)
  return flag ? name.replace(flag, '').trim() : name
}

export function countryOptions(profiles: Profile[], locale: 'ru' | 'en' = 'ru') {
  const flags = new Set<string>()
  for (const profile of profiles) {
    const flag = flagOf(profile.name)
    if (flag) flags.add(flag)
  }
  return [...flags]
    .map(flag => ({ flag, code: countryCode(flag), name: countryName(flag, locale) }))
    .sort((left, right) => left.name.localeCompare(right.name, locale === 'ru' ? 'ru' : 'en'))
}
