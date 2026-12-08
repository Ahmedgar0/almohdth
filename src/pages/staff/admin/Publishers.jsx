import { useMemo, useState } from 'react'
import { api } from '../../../lib/api'
import { Confirm, useToast } from '../../../components/ui'
import { arKey, boothKey, boothQuery } from '../../../lib/search'

export default function Publishers({ publishers, orders = [], reload }) {
  // دور كتبها العملاء ولم تُضف إلى القائمة بعد، مع رقم الجناح الأكثر تكراراً
  const suggested = useMemo(() => {
    const known = new Set(publishers.map((p) => p.name.trim()))
    const m = new Map()
    for (const o of orders) for (const i of o.items) {
      const n = (i.publisher_name || '').trim()
      if (!n || known.has(n) || i.publisher_id) continue
      const e = m.get(n) || { name: n, count: 0, booths: {} }
      e.count += i.quantity
      if (i.booth) e.booths[i.booth] = (e.booths[i.booth] || 0) + 1
      m.set(n, e)
    }
    return [...m.values()]
      .map((e) => ({ ...e, booth: Object.entries(e.booths).sort((a, b) => b[1] - a[1])[0]?.[0] || '' }))
      .sort((a, b) => b.count - a.count)
  }, [publishers, orders])
  const [np, setNp] = useState({ name: '', booth: '' })
  const [bulk, setBulk] = useState('')
  const [toast, show] = useToast()
  const [del, setDel] = useState(null)
  const [q, setQ] = useState('')
  const shown = useMemo(() => {
    const t = q.trim()
    if (!t) return publishers
    const bq = boothQuery(t)
    const k = arKey(t)
    return publishers.filter((p) => (bq && boothKey(p.booth).startsWith(bq.letter + (bq.num ? '-' + bq.num : '')))
      || arKey(p.name).includes(k))
  }, [publishers, q])

  async function add(e) {
    e.preventDefault()
    if (!np.name.trim()) return
    await api.addPublisher({ name: np.name.trim(), booth: np.booth.trim() || null })
    setNp({ name: '', booth: '' })
    reload()
    show('أُضيفت الدار')
  }

  // لصق قائمة: كل سطر «اسم الدار، الجناح»
  async function addBulk() {
    const rows = bulk.split('\n').map((l) => l.split(/[,،\t]/).map((s) => s.trim())).filter((r) => r[0])
    const existing = new Set(publishers.map((p) => p.name))
    let n = 0
    for (const [name, booth] of rows) {
      if (existing.has(name)) continue
      await api.addPublisher({ name, booth: booth || null })
      n++
    }
    setBulk('')
    reload()
    show(`أُضيفت ${n} دار`)
  }

  return (
    <>
      {toast}
      <Confirm open={!!del} title={`حذف «${del?.name}»؟`} body="تبقى الطلبات السابقة كما هي، لكن الدار تختفي من قائمة العملاء." confirmLabel="حذف" danger
        onCancel={() => setDel(null)} onConfirm={async () => { await api.deletePublisher(del.id); setDel(null); reload() }} />
      <div className="s-head">
        <div>
          <h1>دور النشر والأجنحة</h1>
          <p>تظهر للعميل عند اختيار دار النشر، ورقم الجناح يرتّب قوائم فريق المعرض.</p>
        </div>
      </div>
      <div className="cols-2">
        <section className="panel">
          <div className="panel-title"><h3>{publishers.length} دار</h3></div>
          <form className="row" onSubmit={add} style={{ marginBottom: 14 }}>
            <input className="input grow" style={{ minWidth: 160 }} placeholder="اسم دار النشر" value={np.name} onChange={(e) => setNp({ ...np, name: e.target.value })} />
            <input className="input ltr-in" style={{ width: 100 }} placeholder="الجناح" value={np.booth} onChange={(e) => setNp({ ...np, booth: e.target.value })} />
            <button className="btn btn-primary">إضافة</button>
          </form>
          <input className="input sm" style={{ marginBottom: 10 }} placeholder="بحث بالاسم أو الجناح" value={q} onChange={(e) => setQ(e.target.value)} />
          <table className="table">
            <thead><tr><th>الدار</th><th>الجناح</th><th></th></tr></thead>
            <tbody>{shown.slice(0, 200).map((p) => <PubRow key={p.id} p={p} reload={reload} onDelete={() => setDel(p)} />)}</tbody>
          </table>
          {shown.length > 200 && <p className="muted small" style={{ marginTop: 8 }}>يظهر أول 200 من {shown.length}، استخدم البحث للوصول إلى البقية.</p>}
        </section>
        <div className="stack-lg">
        {suggested.length > 0 && (
          <section className="panel">
            <div className="panel-title"><h3>دور كتبها العملاء وليست في القائمة</h3><span className="muted small">{suggested.length}</span></div>
            <p className="muted small" style={{ marginBottom: 10 }}>أضفها لتظهر للعملاء التاليين في الاقتراحات، وتترتب في قوائم المعرض.</p>
            <table className="table">
              <tbody>
                {suggested.slice(0, 15).map((e) => (
                  <tr key={e.name}>
                    <td><div className="strong">{e.name}</div><div className="muted tiny">{e.count} نسخ مطلوبة</div></td>
                    <td>{e.booth ? <span className="booth">{e.booth}</span> : <span className="muted tiny">بلا جناح</span>}</td>
                    <td className="end"><button className="btn btn-sm" onClick={async () => { await api.addPublisher({ name: e.name, booth: e.booth || null }); reload(); show('أُضيفت الدار') }}>إضافة</button></td>
                  </tr>
                ))}
              </tbody>
            </table>
          </section>
        )}
        <section className="panel">
          <div className="panel-title"><h3>إضافة قائمة دفعة واحدة</h3></div>
          <p className="muted small" style={{ marginBottom: 10 }}>الصق القائمة، كل دار في سطر: الاسم ثم فاصلة ثم رقم الجناح. الدور الموجودة لا تتكرر.</p>
          <textarea className="input" style={{ minHeight: 200 }} placeholder={'دار ابن الجوزي، B-14\nدار طيبة، B-03'} value={bulk} onChange={(e) => setBulk(e.target.value)} />
          <button className="btn btn-primary" style={{ marginTop: 12 }} disabled={!bulk.trim()} onClick={addBulk}>إضافة القائمة</button>
        </section>
        </div>
      </div>
    </>
  )
}

function PubRow({ p, reload, onDelete }) {
  const [name, setName] = useState(p.name)
  const [booth, setBooth] = useState(p.booth || '')
  const save = async () => {
    if (name.trim() === p.name && (booth.trim() || null) === (p.booth || null)) return
    await api.updatePublisher(p.id, { name: name.trim() || p.name, booth: booth.trim() || null })
    reload()
  }
  return (
    <tr>
      <td><input className="input sm" value={name} onChange={(e) => setName(e.target.value)} onBlur={save} aria-label="اسم الدار" /></td>
      <td><input className="input sm ltr-in" style={{ width: 90 }} value={booth} onChange={(e) => setBooth(e.target.value)} onBlur={save} aria-label="الجناح" /></td>
      <td><button className="btn btn-quiet btn-sm btn-danger" onClick={onDelete}>حذف</button></td>
    </tr>
  )
}
