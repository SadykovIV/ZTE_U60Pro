import { useEffect, useRef, useState } from 'react'
import { api } from '../../data/api'
import { ApiError } from '../../data/client'
import { parseSnapshot, type Capability, type CapabilityId, type CapabilityState, type Snapshot } from '../../data/capabilities'
import { translate as t, useI18n } from '../../i18n'
import { IBattery, IChip, ICpu, IGlobe, ILaptop, IRefresh, ISettings, IShield, ISignal, ISim, IThermo } from '../../icons'
import { Button } from '../../ui/controls'
import { Card } from '../../ui/primitives'

type Filter = 'all' | CapabilityState
type Phase = 'idle' | 'checking' | 'cancelled' | 'legacy' | 'invalid' | 'busy' | 'failed'
const icons = { memory: IChip, battery: IBattery, firmware: ICpu, signal: ISignal, wan: IGlobe,
  thermal: IThermo, vpn: IShield, ttl: ISettings, launcher: ILaptop, esim: ISim }
const tones = {
  prerequisites_met: 'bg-ok/10 text-ok',
  blocked: 'bg-warn/10 text-warn',
  unknown: 'bg-surface2 text-ink2',
}

function description({ id, reason }: Capability) {
  switch (reason) {
    case 'observed':
      switch (id) {
        case 'memory': return t("Memory statistics are readable.")
        case 'battery': return t("The battery reports a valid charge level.")
        case 'firmware': return t("The modem reports its firmware version.")
        case 'signal': return t("A recent LTE or 5G signal reading is available.")
        case 'wan': return t("The modem reports whether IPv4 is connected.")
        case 'thermal': return t("A recent CPU temperature reading is available.")
      }
      break
    case 'verified': return id === 'launcher' ? t("Both display files match a supported version.")
      : t("The installed component matches a supported version.")
    case 'no_sample': return t("No recent valid reading. Wait for the dashboard to refresh and check again.")
    case 'missing':
      if (id === 'battery') return t("The charge sensor was not found.")
      if (id === 'launcher') return t("A required display file is missing.")
      return t("Component not found. Check the installation in the desktop app.")
    case 'unverified': return t("The agent could not verify the component. Check it in the desktop app.")
    case 'unsupported': return t("The display files, architecture or access rights do not meet the requirements.")
    case 'card_check': return t("This agent includes eSIM support. Check the card separately in the eSIM section.")
    case 'not_built': return t("This agent was built without eSIM support.")
  }
}

function Results({ report }: { report: Snapshot & { time: number } }) {
  const { formatDate } = useI18n()
  const [filter, setFilter] = useState<Filter>('all')
  const labels: Record<CapabilityId, string> = {
    memory: t("Memory"), battery: t("Battery"), firmware: t("Firmware"), signal: t("Signal strength"),
    wan: t("IPv4 connection"), thermal: t("CPU temperature"), vpn: t("VPN controller"),
    ttl: t("IPv4 TTL manager"), launcher: t("Display compatibility"), esim: t("eSIM support"),
  }
  const filters = { all: t("All checks"), prerequisites_met: t("Confirmed"), blocked: t("Restricted"), unknown: t("Insufficient data") }
  const rows = (key: Filter) => report.features.filter(item => key === 'all' || key === item.state)
  return (
    <Card pad={false}>
      <div className="space-y-2.5 px-4 py-3">
        <p role="status" className="tnum text-xs font-medium text-ink2 [text-wrap:balance]">
          {t("Agent {version} · Checked {time}", { version: report.version, time: formatDate(report.time, { dateStyle: 'short', timeStyle: 'medium' }) })}
        </p>
        <div className="grid grid-cols-2 gap-1.5 sm:flex sm:flex-wrap" role="group" aria-label={t("Filter results")}>
          {(Object.keys(filters) as Filter[]).map(key => (
            <button type="button" key={key} aria-pressed={key === filter} disabled={!rows(key).length}
              onClick={() => setFilter(key)}
              className={`rounded-lg px-1.5 py-2 text-xs font-semibold sm:px-2.5 disabled:opacity-50 ${key === filter
                ? 'bg-accent text-white' : 'bg-surface2 text-ink2 hover:text-ink'}`}>
              {filters[key]} <span className="tnum ml-1">{rows(key).length}</span>
            </button>
          ))}
        </div>
      </div>
      <ul>
        {rows(filter).map(item => {
          const Icon = icons[item.id]
          return (
            <li key={item.id} className="grid grid-cols-[auto_1fr_auto] items-center gap-x-2.5 gap-y-1 border-t border-line/8 px-4 py-3">
              <Icon size={17} className="text-ink2" />
              <h3 className="text-[13px] font-semibold text-ink">{labels[item.id]}</h3>
              <span className={`rounded-md px-2 py-1 text-[11px] font-semibold sm:row-span-2 ${tones[item.state]}`}>{filters[item.state]}</span>
              <p className="col-span-2 col-start-2 text-xs leading-relaxed text-ink2 sm:col-span-1 sm:col-start-2">{description(item)}</p>
            </li>
          )
        })}
      </ul>
      <p className="border-t border-line/8 px-4 py-3 text-xs leading-relaxed text-ink2">
        {t("Only the listed prerequisites were checked. Each operation has its own safeguards.")}
      </p>
    </Card>
  )
}

export default function CapabilitiesTab() {
  useI18n()
  const pending = useRef<AbortController | null>(null)
  const [report, setReport] = useState<(Snapshot & { time: number }) | null>(null)
  const [phase, setPhase] = useState<Phase>('idle')
  useEffect(() => () => pending.current?.abort(), [])

  async function check() {
    if (pending.current) return
    const controller = new AbortController()
    pending.current = controller
    setReport(null)
    setPhase('checking')
    try {
      const result = parseSnapshot(await api.capabilities(controller.signal))
      if (controller.signal.aborted) return
      if (!result) return setPhase('invalid')
      setReport({ ...result, time: Date.now() })
      setPhase('idle')
    } catch (error) {
      if (controller.signal.aborted) return
      if (error instanceof ApiError && error.status === 404) setPhase('legacy')
      else if (error instanceof ApiError && error.code === 'CAPABILITIES_BUSY') setPhase('busy')
      else setPhase('failed')
    } finally {
      if (pending.current === controller) pending.current = null
    }
  }

  function cancel() {
    pending.current?.abort()
    pending.current = null
    setPhase('cancelled')
  }

  const messages = {
    idle: '', checking: '', cancelled: t("The check was cancelled."),
    legacy: t("This agent does not support the check. Update it from the desktop app."),
    invalid: t("The report is incomplete or incompatible. Update the agent and reload the dashboard."),
    busy: t("Another check is in progress. Try again shortly."),
    failed: t("Could not get a report. Check the connection and try again."),
  }

  return (
    <div className="space-y-3">
      <Card>
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div className="max-w-xl flex-[1_1_18rem]">
            <h2 className="text-sm font-bold text-ink">{t("Device capabilities")}</h2>
            <p className="mt-1 text-[13px] leading-relaxed text-ink2">
              {t("The agent reads recent measurements and verifies installed components. This check changes no settings.")}
            </p>
          </div>
          <div className="flex flex-wrap items-center gap-2">
            {phase === 'checking' && <Button onClick={cancel}>{t("Cancel")}</Button>}
            <Button variant="primary" loading={phase === 'checking'} onClick={check}>
              {phase !== 'checking' && <IRefresh size={15} />}
              {phase === 'checking' ? t("Checking…") : report || phase !== 'idle' ? t("Check again") : t("Check capabilities")}
            </Button>
          </div>
        </div>
        {messages[phase] && <p role="status" className="mt-3 text-[13px] font-medium text-ink2">{messages[phase]}</p>}
      </Card>
      {report && <Results report={report} />}
    </div>
  )
}
