import { useEffect, useState } from 'react'
import { api, IS_DEMO, DEFAULT_SETTINGS, getCustomer, onCustomer, setCustomer, setStaffMode } from './lib/api'
import OrderWizard from './pages/customer/OrderWizard'
import MyOrders from './pages/customer/MyOrders'
import CustomerLayout from './pages/customer/CustomerLayout'
import StaffApp from './pages/staff/StaffApp'

// الواجهات: العميل على الرابط الرئيسي، والإدارة على /admin، والمعرض على /fair
// (وتعمل أيضاً بالصيغة القديمة #admin و#fair)
const ROUTES = ['order', 'orders', 'admin', 'fair']
const current = () => {
  const path = location.pathname.replace(/\/+$/, '').split('/').pop()
  let h = (location.hash || '').replace('#', '')
  if (h === 'track') h = 'orders'
  if (path === 'admin' || path === 'fair') return path
  return ROUTES.includes(h) ? h : 'order'
}
const modeOf = (r) => (r === 'admin' || r === 'fair' ? r : 'public')

export default function App() {
  const [route, setRoute] = useState(current)
  const [settings, setSettings] = useState(DEFAULT_SETTINGS)
  const [session, setSession] = useState(undefined) // جلسة الفريق (منفصلة لكل واجهة)
  const [customer, setCust] = useState(getCustomer) // حساب العميل (رقم الجوال)

  useEffect(() => {
    const on = () => {
      setRoute(current())
      window.scrollTo(0, 0)
    }
    window.addEventListener('hashchange', on)
    return () => window.removeEventListener('hashchange', on)
  }, [])

  const reloadSettings = () => api.getSettings().then(setSettings).catch(() => {})

  useEffect(() => {
    reloadSettings()
    return onCustomer(setCust)
  }, [])

  const mode = modeOf(route)
  useEffect(() => {
    setStaffMode(mode)
    if (mode === 'public') return setSession(null)
    setSession(undefined)
    let alive = true
    api.getSession().then((s) => alive && setSession(s || null))
    const off = api.onAuth((s) => alive && setSession(s || null))
    return () => { alive = false; off() }
  }, [mode])

  const staff = mode !== 'public'

  return (
    <>
      {IS_DEMO && (
        <div className="demo-bar">
          نسخة تجريبية: البيانات في متصفحك فقط. جرّب الواجهات:
          <a href="#order">العميل</a>·<a href="#admin">الإدارة</a>·<a href="#fair">المعرض</a>·
          <button onClick={() => { api.resetDemo(); try { sessionStorage.clear() } catch { /* */ } setCustomer(null); location.reload() }}>إعادة البيانات</button>
        </div>
      )}
      {staff ? (
        session === undefined ? null : <StaffApp mode={route} session={session} settings={settings} onSettingsSaved={reloadSettings} />
      ) : (
        <CustomerLayout route={route} settings={settings} customer={customer}>
          {route === 'order' && <OrderWizard settings={settings} customer={customer} />}
          {route === 'orders' && <MyOrders customer={customer} />}
        </CustomerLayout>
      )}
    </>
  )
}
