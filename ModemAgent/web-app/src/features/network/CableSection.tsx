import { useState } from 'react'
import { api } from '../../data/api'
import { ApiError } from '../../data/client'
import { vpnErrors } from '../../locales/ru-vpn'
import { usePoll } from '../../data/poll'
import { useI18n } from '../../i18n'
import { Button, Toggle } from '../../ui/controls'
import { confirm } from '../../ui/feedback'
import { Card } from '../../ui/primitives'

export default function CableSection({ locked = false, onChanging }: { locked?: boolean, onChanging?: (pending: boolean) => void }) {
  const { t } = useI18n()
  const { data, error, refresh, mutate } = usePoll('router-cable', async () => {
    try { return await api.cableGet() }
    catch (cause) {
      if (cause instanceof ApiError && cause.status === 404) return null
      throw cause
    }
  }, 15000)
  const [busy, setBusy] = useState(false)
  const [notice, setNotice] = useState('')
  const guest = data?.network === 'guest'
  async function change(next: boolean) {
    if (next && !await confirm({
      title: t('Use the guest network over USB?'),
      body: t('The USB client will need a new DHCP lease. Use the main Wi-Fi to reopen this dashboard and switch back.'),
      confirmLabel: t('Switch'),
    })) return
    onChanging?.(true)
    setBusy(true)
    setNotice('')
    try {
      const updated = await api.cableSet(next)
      mutate(updated)
      if (updated.network !== (next ? 'guest' : 'lan') || (next && !updated.attached)) throw new Error()
      setNotice('Renew the USB client’s DHCP lease or reconnect the cable.')
    } catch (cause) {
      const message = cause instanceof ApiError && cause.code ? vpnErrors[cause.code] : undefined
      setNotice(message ?? 'Could not confirm the cable setting. Open the dashboard on the main Wi-Fi and refresh its status.')
      refresh()
    } finally { setBusy(false); onChanging?.(false) }
  }
  if (!data && !error) return null
  const messages: Record<string, string> = {
    no_port: 'Connect the router’s USB tethering port to the computer.',
    vpn_wait: 'Connect the VPN profile and complete sign-in on the VPN tab.',
    vpn_off: 'Enable a guest VPN profile on the VPN tab.',
    other_bridge: 'The USB port is assigned to another network.',
  }
  return <Card title={t('Guest network / VPN')} action={<Button size="sm" variant="ghost" disabled={locked || busy} onClick={refresh}>{t('Refresh')}</Button>}>
    <div className="flex items-center justify-between gap-3">
      <div>
        <p className="text-[13px] font-semibold text-ink">{t('Network over USB cable')}</p>
        <p className="text-xs text-ink2" role="status">{!data ? (error ? t('Could not read the cable setting.') : t('Loading…'))
          : guest ? (data.attached ? t('Guest network / VPN') : t('Guest network selected. Cable traffic is blocked until the VPN is ready.')) : t('Main network')}</p>
      </div>
      <Toggle checked={guest} disabled={locked || busy || !data || !!error || (!guest && !data.can_enable)}
        onChange={change} label={t('Use guest network over USB')} />
    </div>
    {data?.reason && messages[data.reason] && <p className="mt-2 text-xs text-ink3">{t(messages[data.reason])}</p>}
    {data?.backend === 'ikev2' && <p className="mt-2 text-xs text-ink3">{t('IKEv2 routes private networks and DNS through the VPN. Public IPv4 uses LTE.')}</p>}
    {(notice || (error && data)) && <p className="mt-2 text-xs text-ink2" role="status">{notice ? t(notice) : t('Could not read the cable setting.')}</p>}
  </Card>
}
