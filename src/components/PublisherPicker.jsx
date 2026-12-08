import { useEffect, useId, useMemo, useRef, useState } from 'react'
import { searchPublishers } from '../lib/search'

// حقل دار النشر: يقبل كتابة حرة، ويقترح من دليل المعرض بالاسم أو برقم الجناح
export default function PublisherPicker({ value, publishers, invalid, onType, onPick }) {
  const [open, setOpen] = useState(false)
  const [active, setActive] = useState(0)
  const id = useId()
  const wrap = useRef(null)
  const results = useMemo(() => searchPublishers(publishers, value, 8), [publishers, value])
  const exact = results.length === 1 && results[0].name === String(value || '').trim()
  const show = open && results.length > 0 && !exact

  useEffect(() => {
    const close = (e) => { if (wrap.current && !wrap.current.contains(e.target)) setOpen(false) }
    document.addEventListener('pointerdown', close)
    return () => document.removeEventListener('pointerdown', close)
  }, [])
  useEffect(() => setActive(0), [value])

  function pick(p) {
    onPick(p)
    setOpen(false)
  }

  function onKey(e) {
    if (!show) {
      if (e.key === 'ArrowDown' && results.length) { setOpen(true); e.preventDefault() }
      return
    }
    if (e.key === 'ArrowDown') { setActive((a) => (a + 1) % results.length); e.preventDefault() }
    else if (e.key === 'ArrowUp') { setActive((a) => (a - 1 + results.length) % results.length); e.preventDefault() }
    else if (e.key === 'Enter') { pick(results[active]); e.preventDefault() }
    else if (e.key === 'Escape') setOpen(false)
  }

  return (
    <div className="pub-picker" ref={wrap}>
      <input
        className={`input ${invalid ? 'invalid' : ''}`}
        value={value}
        maxLength={150}
        placeholder="اكتب اسم الدار أو رقم الجناح"
        role="combobox"
        aria-expanded={show}
        aria-controls={`${id}-list`}
        aria-autocomplete="list"
        aria-activedescendant={show ? `${id}-${active}` : undefined}
        autoComplete="off"
        onFocus={() => setOpen(true)}
        onChange={(e) => { onType(e.target.value); setOpen(true) }}
        onKeyDown={onKey}
      />
      {show && (
        <ul className="pub-list" id={`${id}-list`} role="listbox">
          {results.map((p, i) => (
            <li
              key={p.id}
              id={`${id}-${i}`}
              role="option"
              aria-selected={i === active}
              className={i === active ? 'on' : ''}
              onPointerDown={(e) => { e.preventDefault(); pick(p) }}
              onPointerEnter={() => setActive(i)}
            >
              <span className="pub-name">{p.name}{p.country && p.country !== 'السعودية' ? <small>{p.country}</small> : null}</span>
              {p.booth && <span className="pub-booth">{p.booth}</span>}
            </li>
          ))}
        </ul>
      )}
    </div>
  )
}
