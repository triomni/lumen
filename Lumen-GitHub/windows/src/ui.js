import { icon } from './icons.js';

// Small DOM helpers for the Fluent controls used in the inspector.

export function h(tag, attrs = {}, ...children) {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (v == null || v === false) continue;
    if (k === 'class') el.className = v;
    else if (k === 'html') el.innerHTML = v;
    else if (k.startsWith('on')) el.addEventListener(k.slice(2), v);
    else el.setAttribute(k, v === true ? '' : v);
  }
  for (const c of children.flat()) {
    if (c == null || c === false) continue;
    el.append(c instanceof Node ? c : document.createTextNode(c));
  }
  return el;
}

/** Keeps controls in sync when settings change from elsewhere (shortcuts, reset). */
export const refreshers = [];
export const refreshAll = () => refreshers.forEach((f) => f());

export function slider({ label, get, set, min, max, step, format, reset }) {
  const value = h('span', { class: 'value' });
  const input = h('input', { type: 'range', min, max, step, 'aria-label': label });
  const sync = () => {
    const v = get();
    input.value = v;
    input.style.setProperty('--pct', `${((v - min) / (max - min)) * 100}%`);
    value.textContent = format(v);
  };
  input.addEventListener('input', () => {
    set(+input.value);
    sync();
  });
  // Double click restores the default, as in many Windows apps with sliders.
  input.addEventListener('dblclick', () => {
    reset();
    sync();
  });
  sync();
  refreshers.push(sync);
  return h('div', { class: 'row' },
    h('div', { class: 'row-head' }, h('span', {}, label), value),
    h('div', { class: 'slider' }, input));
}

export function toggle({ label, get, set }) {
  const el = h('button', { class: 'toggle', role: 'switch', type: 'button' },
    h('span', { class: 'label' }, label),
    h('span', { class: 'switch' }));
  const sync = () => el.setAttribute('aria-checked', String(!!get()));
  el.addEventListener('click', () => {
    set(!get());
    sync();
  });
  sync();
  refreshers.push(sync);
  return el;
}

export function combo({ label, options, get, set }) {
  const select = h('select', { class: 'combo', 'aria-label': label },
    options.map(([value, text]) => h('option', { value }, text)));
  const sync = () => { select.value = String(get()); };
  select.addEventListener('change', () => set(select.value));
  sync();
  refreshers.push(sync);
  return h('div', { class: 'row' }, h('div', { class: 'row-head' }, h('span', {}, label)), select);
}

export function expander({ id, title, iconName, open, onToggle }, ...body) {
  const el = h('section', { class: `expander${open ? ' open' : ''}` });
  const head = h('button', { class: 'expander-head', type: 'button', 'aria-expanded': String(open) },
    h('span', { html: icon(iconName) }),
    h('span', { class: 'title' }, title),
    h('span', { class: 'chev', html: icon('chevronDown', 16) }));
  head.addEventListener('click', () => {
    const isOpen = el.classList.toggle('open');
    head.setAttribute('aria-expanded', String(isOpen));
    onToggle(id, isOpen);
  });
  el.append(head, h('div', { class: 'expander-body' }, ...body));
  return el;
}

/** Command-bar button with icon; `checked` turns it into a toggle button. */
export function barButton({ iconName, label, title, onClick, accent, subtle = true }) {
  const b = h('button', {
    class: `btn${subtle && !accent ? ' subtle' : ''}${accent ? ' accent' : ''}`,
    type: 'button',
    title: title || label,
    'aria-label': title || label,
  });
  b.innerHTML = icon(iconName) + (label ? `<span class="label-wide">${label}</span>` : '');
  b.addEventListener('click', onClick);
  return b;
}

export function setChecked(button, on) {
  button.classList.toggle('checked', !!on);
  button.setAttribute('aria-pressed', String(!!on));
}

export function formatBytes(n) {
  if (!n && n !== 0) return '';
  const units = ['B', 'KB', 'MB', 'GB'];
  let i = 0;
  while (n >= 1024 && i < units.length - 1) { n /= 1024; i++; }
  return `${n.toFixed(i && n < 10 ? 1 : 0)} ${units[i]}`;
}
