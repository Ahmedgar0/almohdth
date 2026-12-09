import { setCustomer } from '../../lib/api'
import { fmtDate, deliveryText, serviceState } from '../../lib/format'
import logo from '../../assets/logo.png'
import partnerLogo from '../../assets/partner-alizz.svg'

const PARTNER = 'مكتبة العز'

const HERO = {
  order: {
    title: 'كتابك من المعرض، يصلك إلى بابك',
    text: 'اكتب الكتب التي تريدها ودار النشر لكل كتاب. فريقنا يجهّز طلبك، وتصلك الأسعار والمبلغ الكامل على واتساب، وبعد الدفع نشحنه إليك.',
  },
  orders: {
    title: 'طلباتي',
    text: 'تابع مرحلة كل طلب، وادفع من هنا حين يصبح السعر جاهزاً.',
  },
}

export default function CustomerLayout({ route, settings, customer, children }) {
  const h = HERO[route]
  return (
    <>
      <header className="c-header">
        <div className="c-header-in">
          <a href="#order" className="lockup" aria-label={`${settings.store_name} بالشراكة مع ${PARTNER}`}>
            <img className="logo" src={logo} alt={settings.store_name} />
            <span className="lockup-sep" aria-hidden="true" />
            <img className="logo partner" src={partnerLogo} alt={PARTNER} />
          </a>
          <nav className="c-nav">
            <a href="#order" className={route === 'order' ? 'on' : ''}>طلب جديد</a>
            <a href="#orders" className={route === 'orders' ? 'on' : ''}>طلباتي</a>
            {customer && <button className="btn btn-quiet btn-sm" onClick={() => setCustomer(null)} title={`+${customer.dial} ${customer.phone}`}>خروج</button>}
          </nav>
        </div>
      </header>
      <section className="c-hero">
        <div className="c-hero-in">
          <h1>{h.title}</h1>
          <p>{h.text}</p>
          {route === 'order' && (
            <div className="row" style={{ marginTop: 18, gap: 8 }}>
              <span className="meta" style={{ marginTop: 0 }}>خدمة {settings.store_name} و{PARTNER} في {settings.event_name}</span>
              {settings.service_ends_at && serviceState(settings) === 'open' && <span className="meta" style={{ marginTop: 0 }}>آخر موعد للطلب {fmtDate(settings.service_ends_at, true)}</span>}
              {deliveryText(settings) && <span className="meta" style={{ marginTop: 0 }}>تصل الطلبات {deliveryText(settings)}</span>}
            </div>
          )}
        </div>
      </section>
      <main className="c-main">{children}</main>
    </>
  )
}
