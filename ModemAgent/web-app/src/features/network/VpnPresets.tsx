import { useEffect, useRef, useState } from 'react'
import { translate as t, useI18n } from '../../i18n'
import { Button, Field, Input, Segmented } from '../../ui/controls'
import { Card } from '../../ui/primitives'
import { confirm } from '../../ui/feedback'
import { vpnErrors } from '../../locales/ru-vpn'
import { countryCode, countryOptions, flagOf, presetModeLabel, presetProfiles, protocolLabel, stripFlag, type Preset, type PresetMode, type PresetPreview, type Status } from './vpnModel'

type Draft = {
  id?: string
  name: string
  include: string
  exclude: string
  mode: PresetMode
  testUrl: string
  interval: string
  order: string[]
}

function draftFrom(preset?: Preset): Draft {
  return preset ? {
    id: preset.id,
    name: preset.name,
    include: preset.include.join('\n'),
    exclude: preset.exclude.join('\n'),
    mode: preset.mode,
    testUrl: preset.test_url,
    interval: String(Math.max(1, Math.round(preset.interval / 60))),
    order: preset.mode === 'manual' ? preset.order : [],
  } : {
    name: '',
    include: '',
    exclude: '',
    mode: 'fastest',
    testUrl: 'https://www.gstatic.com/generate_204',
    interval: '5',
    order: [],
  }
}

function splitTerms(text: string): string[] {
  const seen = new Set<string>()
  return text.split(/[\n,]+/).map(value => value.trim()).filter(value => {
    const key = value.toLowerCase()
    if (!value || seen.has(key)) return false
    seen.add(key)
    return true
  })
}

function termLabel(term: string): string {
  return flagOf(term) === term ? countryCode(term) : term
}

export function VpnPresets({ status, busy, change, previewPreset }: {
  status: Status
  busy: boolean
  change: (body: Record<string, unknown>) => Promise<boolean>
  previewPreset: (include: string[], exclude: string[], mode: PresetMode, order: string[]) => Promise<PresetPreview>
}) {
  const { locale } = useI18n()
  const [draft, setDraft] = useState<Draft | null>(null)
  const [pinging, setPinging] = useState<string | null>(null)
  const [preview, setPreview] = useState<PresetPreview | null>(null)
  const [previewError, setPreviewError] = useState('')
  const draftRef = useRef(draft)
  const previewRequest = useRef(previewPreset)
  draftRef.current = draft
  previewRequest.current = previewPreset
  const presets = status.presets ?? []
  const ping = status.preset_ping ?? null
  const include = draft ? splitTerms(draft.include) : []
  const exclude = draft ? splitTerms(draft.exclude) : []
  const matchedIds = preview?.ids ?? []
  const matches = preview ? { profiles: presetProfiles(status.profiles, preview.ids), ...preview } : null
  const manualSelection = draft?.mode === 'manual' ? draft.order.filter(id => matchedIds.includes(id)) : []
  const manualMissing = draft?.mode === 'manual' && manualSelection.length === 0
  const countries = countryOptions(status.profiles, locale)
  const intervalMinutes = draft ? Number(draft.interval) : 0
  const draftKey = draft ? `${draft.id ?? 'new'}\u0000${draft.mode}\u0000${draft.order.join(',')}\u0000${draft.include}\u0000${draft.exclude}` : ''

  useEffect(() => {
    const current = draftRef.current
    if (!current) {
      setPreview(null)
      setPreviewError('')
      return
    }
    const include = splitTerms(current.include)
    const exclude = splitTerms(current.exclude)
    const order = current.mode === 'manual' ? current.order : []
    let live = true
    const timer = setTimeout(() => {
      void previewRequest.current(include, exclude, current.mode, order).then(result => {
        if (live) { setPreview(result); setPreviewError('') }
      }).catch((error: unknown) => {
        if (live) {
          setPreview(null)
          setPreviewError(error instanceof Error ? error.message : 'Could not preview this preset.')
        }
      })
    }, 180)
    return () => { live = false; clearTimeout(timer) }
  }, [draftKey])

  function edit(preset?: Preset) {
    if (preset && draft?.id === preset.id) {
      setDraft(null)
      return
    }
    if (!preset && draft && !draft.id) {
      setDraft(null)
      return
    }
    setDraft(draftFrom(preset))
    setPreviewError('')
    setPreview(preset?.match_ids
      ? { ids: preset.match_ids, total: preset.match_count ?? preset.match_ids.length, limit: preset.candidate_limit ?? 0 }
      : null)
  }

  async function save(apply = false) {
    if (!draft || !preview || preview.total === 0 || manualMissing) return
    const seconds = Math.round(Number(draft.interval) * 60)
    if (!draft.name.trim() || !Number.isFinite(seconds) || seconds < 60 || seconds > 3600) return
    if (apply && draft.id) {
      if (!await confirm({
        title: t('Save and apply?'),
        body: t('The VPN will reconnect.'),
        confirmLabel: t('Save and apply'),
      })) return
    }
    const ok = await change({
      action: 'preset_save',
      ...(draft.id ? { id: draft.id } : {}),
      name: draft.name.trim(),
      include,
      exclude,
      mode: draft.mode,
      order: draft.mode === 'manual' ? manualSelection : [],
      test_url: draft.testUrl.trim() || undefined,
      interval: seconds,
    })
    if (!ok) return
    if (apply && draft.id) await change({ action: 'preset_activate', id: draft.id })
    setDraft(null)
  }

  async function pingPreset(id: string) {
    setPinging(id)
    try {
      await change({ action: 'preset_ping', id })
    } finally {
      setPinging(null)
    }
  }

  async function activate(preset: Preset) {
    if (preset.active && status.enabled) {
      await change({ action: 'preset_deactivate', id: preset.id })
      return
    }
    await change({ action: 'preset_activate', id: preset.id })
  }

  async function applyPreset(preset: Preset) {
    if (await confirm({
      title: t('Apply changes') + ' · ' + preset.name,
      body: t('The VPN will reconnect.'),
      confirmLabel: t('Apply changes'),
    })) await change({ action: 'preset_activate', id: preset.id })
  }

  async function remove(preset: Preset) {
    if (await confirm({
      title: t('Delete preset') + ' · ' + preset.name,
      body: t('Profiles and subscriptions are kept.'),
      danger: true,
      confirmLabel: t('Delete'),
    })) await change({ action: 'preset_delete', id: preset.id })
  }

  function toggleManual(id: string) {
    setDraft(current => {
      if (!current || current.mode !== 'manual') return current
      const order = current.order.includes(id) ? current.order.filter(item => item !== id) : [...current.order, id]
      return { ...current, order }
    })
  }

  function toggleCountry(flag: string, group: 'include' | 'exclude') {
    setDraft(current => {
      if (!current) return current
      const currentInclude = splitTerms(current.include)
      const currentExclude = splitTerms(current.exclude)
      const active = (group === 'include' ? currentInclude : currentExclude).includes(flag)
      const nextInclude = currentInclude.filter(term => term !== flag)
      const nextExclude = currentExclude.filter(term => term !== flag)
      if (!active) (group === 'include' ? nextInclude : nextExclude).push(flag)
      return { ...current, include: nextInclude.join('\n'), exclude: nextExclude.join('\n') }
    })
  }

  function countryPill(country: { flag: string; code: string; name: string }, group: 'include' | 'exclude') {
    const active = (group === 'include' ? include : exclude).includes(country.flag)
    return <button
      key={group + country.flag}
      type="button"
      disabled={busy}
      onClick={() => toggleCountry(country.flag, group)}
      className={`flex items-center gap-1.5 rounded-full border px-2.5 py-1 text-xs transition-colors ${
        active
          ? group === 'include'
            ? 'border-ok/50 bg-ok/10 text-ok'
            : 'border-danger/50 bg-danger/10 text-danger'
          : 'border-line/15 text-ink2 hover:bg-surface2'
      }`}
    >
      <span className="rounded bg-surface2 px-1 font-mono text-[10px] font-bold text-ink">{country.code}</span>
      {country.name}
    </button>
  }

  function renderEditor() {
    if (!draft) return null
    const listPing = ping?.preset_id === draft.id ? ping : null
    const isActive = draft.id ? status.presets?.some(preset => preset.id === draft.id && preset.active) === true : false
    const total = preview?.total ?? 0
    const limit = preview?.limit ?? 0
    const profiles = matches?.profiles ?? []
    const saveDisabled = busy || !preview || !draft.name.trim() || !(intervalMinutes >= 1 && intervalMinutes <= 60) || total === 0 || manualMissing
    return <section className="w-full min-w-0 space-y-3 rounded-xl bg-surface2/60 p-4" aria-label={t('Edit preset')}>
      <div className="flex items-center justify-between gap-2">
        <h3 className="text-sm font-semibold text-ink">{draft.id ? t('Edit preset') : t('New preset')}</h3>
        <Button onClick={() => setDraft(null)}>{t('Close')}</Button>
      </div>
      <div className="w-full min-w-0 sm:w-[calc(50%_-_0.375rem)]">
        <Field label={t('Preset name')}>
          <Input value={draft.name} maxLength={64} disabled={busy} onChange={event => setDraft({ ...draft, name: event.target.value })} />
        </Field>
      </div>
      <div className="mt-4 flex flex-wrap items-start justify-between gap-3 border-t border-line/10 pt-4">
        <div className="shrink-0">
          <p className="mb-1 block text-[11px] font-semibold uppercase tracking-wider text-ink3">{t('Operating mode')}</p>
          <Segmented
            value={draft.mode}
            disabled={busy}
            onChange={mode => setDraft({ ...draft, mode, ...(mode === 'manual' ? {} : { order: [] }) })}
            options={[
              { value: 'fastest', label: t('Fastest') },
              { value: 'ordered', label: t('Ordered failover') },
              { value: 'manual', label: t('Manual') },
            ]}
          />
        </div>
        <div className="flex items-center gap-2 self-start">
          {draft.id && listPing && <span className="text-xs text-ink3">{t('Checked')}: {new Date(listPing.at * 1000).toLocaleTimeString()}</span>}
          {draft.id
            ? <Button loading={pinging === draft.id} disabled={busy || total === 0} onClick={() => void pingPreset(draft.id!)}>{t('Check latency')}</Button>
            : <span className="text-xs text-ink3">{t('Save the preset before checking latencies.')}</span>}
        </div>
      </div>
        {!preview && !previewError && <p className="text-xs text-ink3">{t('Checking filters…')}</p>}
        {previewError && <p className="text-xs text-danger">{t(previewError)}</p>}
        {preview && total === 0 && <p className="text-xs text-danger">{t('This preset matches no profiles.')}</p>}
        {manualMissing && total > 0 && <p className="text-xs text-danger">{t('Select at least one profile.')}</p>}
      <p className="text-xs text-ink3">{draft.mode === 'manual' ? t('Click profiles to choose fallback order.') : t('All matching profiles are used.')}</p>
      <div className="flex flex-wrap gap-2">
        {profiles.map(profile => {
          const flag = flagOf(profile.name)
          const code = flag ? countryCode(flag) : ''
          const name = stripFlag(profile.name)
          const manual = draft.mode === 'manual'
          const selected = manual && manualSelection.includes(profile.id)
          const number = manual ? draft.order.indexOf(profile.id) + 1 : 0
          const result = listPing?.results.find(item => item.id === profile.id)
          return <div
            key={profile.id}
            onClick={() => { if (!busy && manual) toggleManual(profile.id) }}
            className={`relative flex min-h-[64px] w-[220px] shrink-0 flex-col justify-center rounded-lg border p-2.5 transition-colors ${
              selected ? 'border-accent/60 bg-accent/10' : 'border-line/10 bg-surface'
            } ${manual ? 'cursor-pointer hover:border-line/25' : 'cursor-default'}`}
          >
            {number > 0 && <span className="absolute -left-1.5 -top-1.5 flex h-5 w-5 items-center justify-center rounded-full bg-accent text-[10px] font-bold text-white">{number}</span>}
            <div className="flex items-center gap-1.5">
              {code && <span className="shrink-0 rounded bg-surface2 px-1 font-mono text-[10px] font-bold text-ink2">{code}</span>}
              <span className="min-w-0 flex-1 truncate text-xs font-semibold text-ink">{name}</span>
            </div>
            <div className="mt-1 flex flex-wrap items-center gap-1 text-[10px] text-ink3">
              <span className="rounded bg-surface2 px-1.5 py-0.5">{protocolLabel(profile.protocol)}</span>
              {profile.transport && <span className="rounded bg-surface2 px-1.5 py-0.5">{profile.transport.toUpperCase()}</span>}
              {result && <span className={`ml-auto ${result.ok ? 'text-ink2' : 'text-danger'}`}>{result.ok ? result.delay_ms + ' ms' : t('No reply')}</span>}
            </div>
          </div>
        })}
        {preview && !profiles.length && <p className="text-xs text-ink2">{t('This preset matches no profiles.')}</p>}
      </div>
      <div className="mt-5 border-t border-line/10 pt-4">
        <p className="text-[11px] font-semibold uppercase tracking-wider text-ink3">{t('Filters')}</p>
        <div className="mt-2 grid gap-3 sm:grid-cols-2">
          <div className="rounded-xl border border-ok/40 bg-ok/5 p-3">
            <p className="text-[11px] font-semibold uppercase tracking-wider text-ok">{t('Only these countries')}</p>
            <div className="mt-2 flex flex-wrap gap-1.5">
              {countries.map(country => countryPill(country, 'include'))}
            </div>
          </div>
          <div className="rounded-xl border border-danger/40 bg-danger/5 p-3">
            <p className="text-[11px] font-semibold uppercase tracking-wider text-danger">{t('Except these countries')}</p>
            <div className="mt-2 flex flex-wrap gap-1.5">
              {countries.map(country => countryPill(country, 'exclude'))}
            </div>
          </div>
        </div>
      </div>
      <details className="text-xs text-ink2">
        <summary className="cursor-pointer">{t('Name filters')}</summary>
        <div className="mt-2 grid gap-3 sm:grid-cols-2">
          <Field label={t('Include names')} hint={t('One term per line or comma-separated. Empty matches every profile.')}>
            <textarea
              className="min-h-16 w-full rounded-lg border border-line/15 bg-surface p-3 text-xs text-ink"
              value={draft.include}
              disabled={busy}
              onChange={event => setDraft({ ...draft, include: event.target.value })}
            />
          </Field>
          <Field label={t('Exclude names')} hint={t('Matching profiles are removed even when included.')}>
            <textarea
              className="min-h-16 w-full rounded-lg border border-line/15 bg-surface p-3 text-xs text-ink"
              value={draft.exclude}
              disabled={busy}
              onChange={event => setDraft({ ...draft, exclude: event.target.value })}
            />
          </Field>
        </div>
      </details>
      <div className="grid gap-3 sm:grid-cols-2">
        <Field label={t('Test URL')} hint={t('Used for latency and background health checks.')}>
          <Input value={draft.testUrl} disabled={busy} onChange={event => setDraft({ ...draft, testUrl: event.target.value })} />
        </Field>
        <Field label={t('Check interval (minutes)')}>
          <Input
            type="number"
            min={1}
            max={60}
            value={draft.interval}
            disabled={busy}
            onChange={event => setDraft({ ...draft, interval: event.target.value })}
          />
        </Field>
      </div>
      {preview && draft.mode !== 'manual' && limit > 0 && total > limit && <p className="text-xs text-danger">{t('This preset matches more than 64 profiles. Narrow the filter.')}</p>}
      <div className="flex flex-wrap items-center gap-2">
        <Button
          variant="primary"
          disabled={saveDisabled}
          onClick={() => void save()}
        >
          {t('Save preset')}
        </Button>
        {isActive && <Button
          variant="primary"
          disabled={saveDisabled}
          onClick={() => void save(true)}
        >
          {t('Save and apply')}
        </Button>}
        <p className="text-xs text-ink3">{t('The check runs for the saved preset. Save changes first.')}</p>
      </div>
    </section>
  }

  if (status.preset_error) return <Card title={t('VPN presets')}>
    <p className="text-[13px] text-danger">{t(vpnErrors[status.preset_error] ?? 'Presets are unavailable. The modem could not read the preset file.')}</p>
    <p className="mt-1 text-xs text-ink3">{t('Profiles and the active VPN connection are unaffected.')}</p>
  </Card>

  return <Card title={t('VPN presets')}>
    <div className="flex flex-wrap items-start justify-between gap-3">
      <div className="min-w-0">
        <p className="text-[13px] text-ink2">{t('Saved filters and a profile selection rule. One preset is active at a time.')}</p>
        <p className="mt-1 text-xs text-ink3">{t('IKEv2 profiles are not available in presets.')}</p>
      </div>
      <Button disabled={busy} onClick={() => edit()}>{t('New preset')}</Button>
    </div>
    {draft && !draft.id && <div className="mt-3">{renderEditor()}</div>}
    {presets.map(preset => {
      const matchCount = preset.match_count ?? preset.candidate_count ?? 0
      const limit = preset.candidate_limit ?? 0
      const selectedCount = preset.mode === 'manual' ? preset.candidate_count ?? 0 : 0
      return <div key={preset.id} className="mt-3 rounded-lg border border-line/10 p-3">
        <div className="flex flex-wrap items-start justify-between gap-2">
          <div className="min-w-0">
            <p className="text-sm font-semibold text-ink">
              {preset.name}
              {preset.active && <span className="ml-2 text-xs text-accent">{t('Active preset')}</span>}
            </p>
            <p className="text-xs text-ink2">
              {t('Operating mode')}: {t(presetModeLabel(preset.mode))} · {t('Matches')}: {matchCount}
              {preset.mode === 'manual' && <> · {t('Selected')}: {selectedCount}</>}
            </p>
            <p className="break-words text-xs text-ink2">
              {preset.include.length ? preset.include.map(termLabel).join(', ') : t('All profiles')}
              {preset.exclude.length ? ' · ' + t('Exclude') + ': ' + preset.exclude.map(termLabel).join(', ') : ''}
            </p>
            {preset.selected_name && (preset.mode === 'manual' || preset.active) && <p className="break-words text-xs text-ink2">
              {t(preset.mode === 'manual' ? 'Selected profile' : 'Active profile')}: {stripFlag(preset.selected_name)}
              {typeof preset.delay_ms === 'number' ? ' · ' + preset.delay_ms + ' ms' : ''}
            </p>}
            {preset.active && preset.applied === false && <p className="mt-1 text-xs text-ink2">
              {status.enabled ? t('Changes are saved. Apply them to reconnect.') : t('Changes are saved. They apply when the VPN is turned on.')}
            </p>}
            {preset.mode !== 'manual' && limit > 0 && matchCount > limit &&
              <p className="mt-1 text-xs text-danger">{t('This preset matches more than 64 profiles. Narrow the filter.')}</p>}
            {(preset.candidate_count ?? 0) === 0 &&
              <p className="mt-1 text-xs text-danger">{preset.mode === 'manual' ? t('Select at least one profile.') : t('This preset matches no profiles.')}</p>}
          </div>
          <div className="flex flex-wrap gap-2">
            {preset.active && preset.applied === false && status.enabled && <Button variant="primary" disabled={busy} onClick={() => void applyPreset(preset)}>
              {t('Apply changes')}
            </Button>}
            <Button disabled={busy || (preset.candidate_count ?? 0) === 0} onClick={() => void activate(preset)}>
              {preset.active && status.enabled ? t('Turn off') : t('Activate')}
            </Button>
            <Button disabled={busy} onClick={() => edit(preset)}>{t('Edit')}</Button>
            <Button disabled={busy} onClick={() => void remove(preset)}>{t('Delete')}</Button>
          </div>
        </div>
        {draft?.id === preset.id && <div className="mt-3">{renderEditor()}</div>}
      </div>
    })}
  </Card>
}
