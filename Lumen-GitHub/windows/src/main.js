import { Viewer, DEFAULTS, MODES } from './viewer.js';
import { PRESETS, SWATCHES } from './environments.js';
import { loadModel, FORMATS, FORMAT_NAMES } from './loaders.js';
import { t, formatNumber } from './i18n.js';
import { icon } from './icons.js';
import {
  h, slider, toggle, combo, expander, barButton, setChecked, formatBytes, refreshAll,
} from './ui.js';
import {
  isTauri, isWindows, openModelDialog, openHdriDialog, savePng, watchDrops,
  watchOpenRequests, sourceFromPath, hdriFromPath, setWindowTitle,
} from './platform.js';

if (isTauri && isWindows) document.documentElement.classList.add('mica');

// ---------- Settings (persisted) ----------

const STORE = 'lumen.settings.v1';
const UI_STORE = 'lumen.ui.v1';
const RECENT_STORE = 'lumen.recent.v1';
const read = (key, fallback) => {
  try { return { ...fallback, ...JSON.parse(localStorage.getItem(key) || '{}') }; } catch { return { ...fallback }; }
};
const settings = read(STORE, DEFAULTS);
if (settings.environment === 'custom') settings.environment = 'studio';
settings.clip = -1;
const uiState = read(UI_STORE, { inspector: true, open: { environment: true, light: true } });

let saveTimer = 0;
const save = () => {
  clearTimeout(saveTimer);
  saveTimer = setTimeout(() => {
    localStorage.setItem(STORE, JSON.stringify(settings));
    localStorage.setItem(UI_STORE, JSON.stringify(uiState));
  }, 300);
};

// ---------- Layout ----------

const app = document.getElementById('app');
const viewportEl = h('div', { class: 'viewport empty' });
const pane = h('aside', { class: 'pane', 'aria-label': t.inspector });
const commandbar = h('header', { class: 'commandbar' });
app.append(commandbar, h('div', { class: 'main' }, viewportEl, pane));

const viewer = new Viewer(viewportEl, settings);
const set = (key, apply) => (v) => { settings[key] = v; apply(); save(); };
const resetKey = (key, apply) => () => { settings[key] = DEFAULTS[key]; apply(); save(); };

// ---------- Command bar ----------

const openMain = barButton({ iconName: 'open', label: t.open, title: `${t.openModel} (Ctrl+O)`, subtle: false, onClick: () => openFromDialog() });
openMain.classList.add('split-main');
const openMore = barButton({ iconName: 'chevronDown', title: t.recent, subtle: false, onClick: (e) => toggleMenu(e.currentTarget) });
openMore.classList.add('split-more');
openMore.querySelector('.icon').setAttribute('width', 16);

const modeGroup = h('div', { class: 'segmented', role: 'radiogroup' });
const modeButtons = MODES.map((mode, i) => {
  const b = h('button', {
    type: 'button', role: 'radio', title: `${t[mode]} (Ctrl+${i + 1})`, 'aria-label': t[mode], html: icon(mode),
    onclick: () => setMode(mode),
  });
  modeGroup.append(b);
  return b;
});

const turntableBtn = barButton({ iconName: 'turntable', title: t.turntable, onClick: () => setTurntable(!settings.turntable) });
const gridBtn = barButton({ iconName: 'grid', title: t.grid, onClick: () => setGrid(!settings.grid) });
const floorBtn = barButton({ iconName: 'floor', title: t.floor, onClick: () => setFloor(!settings.floor) });
const playBtn = barButton({ iconName: 'pause', title: t.pause, onClick: () => setPlaying(!settings.playing) });
const resetBtn = barButton({ iconName: 'reset', title: t.resetView, onClick: () => viewer.frame() });
const snapBtn = barButton({ iconName: 'camera', title: t.snapshot, onClick: () => takeSnapshot() });
const paneBtn = barButton({ iconName: 'pane', title: t.inspector, onClick: () => setInspector(!uiState.inspector) });

commandbar.append(
  openMain, openMore,
  h('div', { class: 'sep' }), modeGroup,
  h('div', { class: 'sep' }), turntableBtn, gridBtn, floorBtn, playBtn,
  h('div', { class: 'sep' }), resetBtn, snapBtn,
  h('div', { class: 'spacer' }), paneBtn,
);

function syncBar() {
  modeButtons.forEach((b, i) => {
    const on = MODES[i] === settings.mode;
    b.classList.toggle('checked', on);
    b.setAttribute('aria-checked', String(on));
  });
  setChecked(turntableBtn, settings.turntable);
  setChecked(gridBtn, settings.grid);
  setChecked(floorBtn, settings.floor);
  setChecked(paneBtn, uiState.inspector);
  const hasAnim = viewer.animations.length > 0;
  playBtn.disabled = !hasAnim;
  playBtn.innerHTML = icon(settings.playing ? 'pause' : 'play');
  playBtn.title = settings.playing ? t.pause : t.play;
  const noModel = !viewer.model;
  resetBtn.disabled = noModel;
  snapBtn.disabled = noModel;
}

function setMode(mode) { settings.mode = mode; viewer.applyMode(); syncBar(); save(); }
function setTurntable(on) { viewer.setTurntable(on); syncBar(); save(); }
function setGrid(on) { settings.grid = on; viewer.applyScene(); syncBar(); refreshAll(); save(); }
function setFloor(on) { settings.floor = on; viewer.applyLights(); syncBar(); refreshAll(); save(); }
function setPlaying(on) { viewer.setPlaying(on); syncBar(); save(); }
function setInspector(on) { uiState.inspector = on; pane.hidden = !on; syncBar(); save(); }

// ---------- Recent files & menu ----------

const loadRecent = () => { try { return JSON.parse(localStorage.getItem(RECENT_STORE) || '[]'); } catch { return []; } };
function addRecent(path) {
  if (!path) return;
  const list = [path, ...loadRecent().filter((p) => p !== path)].slice(0, 8);
  localStorage.setItem(RECENT_STORE, JSON.stringify(list));
  renderRecent();
}
const fileName = (p) => p.split(/[\\/]/).pop();
const folderOf = (p) => p.slice(0, Math.max(p.lastIndexOf('\\'), p.lastIndexOf('/')));

const recentItem = (path, after) => h('button', {
  class: 'list-item', type: 'button', title: path,
  onclick: () => { after?.(); openSource(() => sourceFromPath(path)); },
}, h('span', { html: icon('file') }), h('span', { class: 'text' },
  h('span', { class: 'name' }, fileName(path)), h('span', { class: 'path' }, folderOf(path))));

const menu = h('div', { class: 'menu', role: 'menu', hidden: true });
document.body.append(menu);
function toggleMenu(anchor) {
  if (!menu.hidden) { menu.hidden = true; return; }
  const recent = loadRecent();
  const items = [
    h('div', { class: 'header' }, t.recent),
    ...(isTauri
      ? (recent.length ? recent.map((p) => recentItem(p, () => { menu.hidden = true; })) : [h('div', { class: 'empty' }, t.noRecent)])
      : [h('div', { class: 'empty' }, t.noRecent)]),
    h('hr'),
    h('button', { class: 'list-item', type: 'button', onclick: () => { menu.hidden = true; loadHdri(); } },
      h('span', { html: icon('image') }), h('span', { class: 'text' }, t.loadHdri)),
    recent.length ? h('button', {
      class: 'list-item', type: 'button',
      onclick: () => { localStorage.removeItem(RECENT_STORE); renderRecent(); menu.hidden = true; },
    }, h('span', { html: icon('dismiss') }), h('span', { class: 'text' }, t.clearRecent)) : null,
  ];
  menu.replaceChildren(...items.filter(Boolean));
  const r = anchor.getBoundingClientRect();
  menu.style.left = `${Math.max(8, r.left - 90)}px`;
  menu.style.top = `${r.bottom + 4}px`;
  menu.hidden = false;
}
document.addEventListener('pointerdown', (e) => {
  if (!menu.hidden && !menu.contains(e.target) && !openMore.contains(e.target)) menu.hidden = true;
});

// ---------- Viewport overlays ----------

const welcomeRecent = h('div', { class: 'welcome-recent', hidden: true });
const welcome = h('div', { class: 'welcome' },
  h('div', { class: 'welcome-card' },
    h('img', { src: './icon.png', alt: '' }),
    h('h1', {}, t.welcomeTitle),
    h('p', {}, t.welcomeText),
    h('button', { class: 'btn accent', type: 'button', onclick: () => openFromDialog(), html: icon('open') + `<span>${t.openModel}</span>` }),
    h('div', { class: 'formats' }, t.formatsHint),
    welcomeRecent));
function renderRecent() {
  const list = isTauri ? loadRecent() : [];
  welcomeRecent.hidden = !list.length;
  welcomeRecent.replaceChildren(h('h2', {}, t.recent), ...list.slice(0, 5).map((p) => recentItem(p)));
}

const loadingName = h('div', { class: 'text' });
const loadingSub = h('div', { class: 'sub' });
const loading = h('div', { class: 'loading', hidden: true },
  h('div', { class: 'loading-card' }, h('div', { class: 'ring' }), h('div', { style: 'min-width:0' }, loadingName, loadingSub)));

const errorText = h('span');
const infobar = h('div', { class: 'infobar', role: 'alert', hidden: true },
  h('span', { html: icon('error') }),
  h('div', { class: 'msg' }, h('b', {}, t.loadFailed), errorText),
  h('button', { class: 'btn subtle', type: 'button', title: t.close, 'aria-label': t.close, html: icon('dismiss', 16), onclick: () => { infobar.hidden = true; } }));

const infoCard = h('div', { class: 'info-card', hidden: true });
const drop = h('div', { class: 'drop', hidden: true }, t.dropHere);
const toast = h('div', { class: 'toast', role: 'status', hidden: true });
viewportEl.append(welcome, infoCard, loading, infobar, drop, toast);

function showToast(text) {
  toast.innerHTML = icon('check', 16);
  toast.append(text);
  toast.hidden = false;
  clearTimeout(showToast.timer);
  showToast.timer = setTimeout(() => { toast.hidden = true; }, 2500);
}

function showInfo(source, stats, ms) {
  const dims = stats.size;
  const fmt = (n) => (Math.abs(n) >= 100 ? n.toFixed(0) : Math.abs(n) >= 1 ? n.toFixed(2) : n.toPrecision(2));
  const rows = [
    stats.meshes && [t.meshes, formatNumber(stats.meshes)],
    stats.vertices && [t.vertices, formatNumber(stats.vertices)],
    stats.triangles && [t.triangles, formatNumber(stats.triangles)],
    stats.points && [t.points, formatNumber(stats.points)],
    [t.materials, formatNumber(stats.materials)],
    [t.textures, formatNumber(stats.textures)],
    viewer.animations.length && [t.animations, formatNumber(viewer.animations.length)],
    [t.size, `${fmt(dims.x)} × ${fmt(dims.y)} × ${fmt(dims.z)}`],
    [t.loadTime, `${formatNumber(ms)} ms`],
  ].filter(Boolean);
  infoCard.replaceChildren(
    h('div', { class: 'title', title: source.name }, source.name),
    h('div', { class: 'format' }, `${FORMAT_NAMES[FORMATS[source.ext]] || source.ext.toUpperCase()} · ${formatBytes(source.size)}`),
    h('dl', {}, rows.flatMap(([k, v]) => [h('dt', {}, k), h('dd', {}, v)])),
  );
  infoCard.hidden = false;
}

// ---------- Inspector ----------

const pct = (v) => `${Math.round(v * 100)} %`;
const deg = (v) => `${Math.round(v)}°`;
const onToggleSection = (id, open) => { uiState.open[id] = open; save(); };
const applyEnv = () => { viewer.applyEnvironment(); syncPresets(); };

const presetButtons = PRESETS.map((id) => h('button', {
  class: 'preset', type: 'button', onclick: () => { settings.environment = id; applyEnv(); save(); },
}, h('span', { class: 'swatch', style: `background:${SWATCHES[id]}` }), t.presets[id]));
function syncPresets() {
  presetButtons.forEach((b, i) => b.classList.toggle('checked', settings.environment === PRESETS[i]));
}

const animationRow = h('div');
function renderAnimationControls() {
  const clips = viewer.animations;
  animationRow.replaceChildren();
  if (!clips.length) return;
  animationRow.append(
    h('div', { class: 'group-label' }, t.animation),
    combo({
      label: t.animation,
      options: [[-1, t.allClips], ...clips.map((c, i) => [i, c.name || `Clip ${i + 1}`])],
      get: () => settings.clip,
      set: (v) => viewer.playClip(+v),
    }),
    slider({
      label: t.speed, min: 0.1, max: 2, step: 0.05, format: (v) => `${v.toFixed(2)}×`,
      get: () => settings.speed, set: set('speed', () => {}), reset: resetKey('speed', () => {}),
    }),
  );
}

pane.append(
  expander({ id: 'environment', title: t.environment, iconName: 'environment', open: !!uiState.open.environment, onToggle: onToggleSection },
    h('div', { class: 'presets' }, presetButtons),
    h('button', { class: 'btn wide', type: 'button', onclick: () => loadHdri(), html: icon('image') + `<span>${t.loadHdri}</span>` }),
    slider({ label: t.intensity, min: 0, max: 3, step: 0.01, format: pct, get: () => settings.envIntensity, set: set('envIntensity', applyEnv), reset: resetKey('envIntensity', applyEnv) }),
    slider({ label: t.rotation, min: 0, max: 360, step: 1, format: deg, get: () => settings.envRotation, set: set('envRotation', applyEnv), reset: resetKey('envRotation', applyEnv) }),
    combo({ label: t.background, options: [['environment', t.bgEnvironment], ['neutral', t.bgNeutral]], get: () => settings.background, set: set('background', applyEnv) }),
    slider({ label: t.blur, min: 0, max: 1, step: 0.01, format: pct, get: () => settings.backgroundBlur, set: set('backgroundBlur', applyEnv), reset: resetKey('backgroundBlur', applyEnv) }),
  ),
  expander({ id: 'light', title: t.light, iconName: 'light', open: !!uiState.open.light, onToggle: onToggleSection },
    h('div', { class: 'group-label' }, t.keyLight),
    slider({ label: t.strength, min: 0, max: 8, step: 0.05, format: (v) => v.toFixed(2), get: () => settings.keyIntensity, set: set('keyIntensity', () => viewer.applyLights()), reset: resetKey('keyIntensity', () => viewer.applyLights()) }),
    slider({ label: t.direction, min: -180, max: 180, step: 1, format: deg, get: () => settings.keyAzimuth, set: set('keyAzimuth', () => viewer.applyLights()), reset: resetKey('keyAzimuth', () => viewer.applyLights()) }),
    slider({ label: t.height, min: 5, max: 90, step: 1, format: deg, get: () => settings.keyElevation, set: set('keyElevation', () => viewer.applyLights()), reset: resetKey('keyElevation', () => viewer.applyLights()) }),
    slider({ label: t.temperature, min: 2000, max: 10000, step: 100, format: (v) => `${formatNumber(v)} K`, get: () => settings.keyTemperature, set: set('keyTemperature', () => viewer.applyLights()), reset: resetKey('keyTemperature', () => viewer.applyLights()) }),
    slider({ label: t.fill, min: 0, max: 3, step: 0.05, format: (v) => v.toFixed(2), get: () => settings.fill, set: set('fill', () => viewer.applyLights()), reset: resetKey('fill', () => viewer.applyLights()) }),
    toggle({ label: t.shadows, get: () => settings.shadows, set: set('shadows', () => viewer.applyLights()) }),
    slider({ label: t.softness, min: 0, max: 1, step: 0.01, format: pct, get: () => settings.shadowSoftness, set: set('shadowSoftness', () => viewer.applyLights()), reset: resetKey('shadowSoftness', () => viewer.applyLights()) }),
  ),
  expander({ id: 'camera', title: t.camera, iconName: 'aperture', open: !!uiState.open.camera, onToggle: onToggleSection },
    slider({ label: t.exposure, min: -4, max: 4, step: 0.05, format: (v) => `${v > 0 ? '+' : ''}${v.toFixed(2)} EV`, get: () => settings.exposure, set: set('exposure', () => viewer.applyCamera()), reset: resetKey('exposure', () => viewer.applyCamera()) }),
    combo({
      label: t.toneMapping,
      options: [['neutral', 'Khronos PBR Neutral'], ['aces', 'ACES Filmic'], ['agx', 'AgX'], ['linear', 'Linear']],
      get: () => settings.toneMapping, set: set('toneMapping', () => viewer.applyCamera()),
    }),
    slider({ label: t.bloom, min: 0, max: 1, step: 0.01, format: pct, get: () => settings.bloom, set: set('bloom', () => viewer.applyCamera()), reset: resetKey('bloom', () => viewer.applyCamera()) }),
    slider({ label: t.ssao, min: 0, max: 1, step: 0.01, format: pct, get: () => settings.ssao, set: set('ssao', () => viewer.applyCamera()), reset: resetKey('ssao', () => viewer.applyCamera()) }),
    slider({ label: t.vignette, min: 0, max: 1, step: 0.01, format: pct, get: () => settings.vignette, set: set('vignette', () => viewer.applyCamera()), reset: resetKey('vignette', () => viewer.applyCamera()) }),
    slider({ label: t.contrast, min: -0.5, max: 0.5, step: 0.01, format: (v) => `${v > 0 ? '+' : ''}${Math.round(v * 100)} %`, get: () => settings.contrast, set: set('contrast', () => viewer.applyCamera()), reset: resetKey('contrast', () => viewer.applyCamera()) }),
    slider({ label: t.saturation, min: -1, max: 1, step: 0.01, format: (v) => `${v > 0 ? '+' : ''}${Math.round(v * 100)} %`, get: () => settings.saturation, set: set('saturation', () => viewer.applyCamera()), reset: resetKey('saturation', () => viewer.applyCamera()) }),
    slider({ label: t.fov, min: 15, max: 90, step: 1, format: deg, get: () => settings.fov, set: set('fov', () => viewer.applyCamera()), reset: resetKey('fov', () => viewer.applyCamera()) }),
  ),
  expander({ id: 'scene', title: t.scene, iconName: 'scene', open: !!uiState.open.scene, onToggle: onToggleSection },
    toggle({ label: t.grid.replace(/ \(.*\)/, ''), get: () => settings.grid, set: (v) => setGrid(v) }),
    toggle({ label: t.floor, get: () => settings.floor, set: (v) => setFloor(v) }),
    toggle({ label: t.zUp, get: () => settings.zUp, set: (v) => { viewer.setZUp(v); save(); } }),
    animationRow,
    h('button', {
      class: 'btn wide', type: 'button',
      onclick: () => {
        Object.assign(settings, DEFAULTS, { clip: settings.clip });
        viewer.applyAll();
        viewer.setZUp(settings.zUp);
        syncBar(); syncPresets(); refreshAll(); save();
      },
    }, t.resetSettings),
  ),
);
pane.hidden = !uiState.inspector;
syncPresets();

// ---------- Loading ----------

let current = null;
let loadToken = 0;

function disposeObject(object) {
  object.traverse((o) => {
    o.geometry?.dispose();
    for (const m of [].concat(o.material || [])) m.dispose?.();
  });
}

async function openSource(getSource) {
  const token = ++loadToken;
  infobar.hidden = true;
  loadingName.textContent = t.loading;
  loadingSub.textContent = '';
  const showTimer = setTimeout(() => { loading.hidden = false; }, 120);
  const started = performance.now();
  let source = null;
  try {
    source = await getSource();
    if (!source) return;
    loadingName.textContent = source.name;
    loadingSub.textContent = formatBytes(source.size);
    const onProgress = (e) => {
      if (e.lengthComputable && e.total > 2e6) {
        loadingSub.textContent = `${formatBytes(e.loaded)} / ${formatBytes(e.total)}`;
      }
    };
    const { object, animations } = await loadModel(source.index, source.ext, viewer.renderer, onProgress);
    if (token !== loadToken) { disposeObject(object); source.index.dispose(); return; }
    settings.clip = -1;
    const stats = viewer.setModel(object, animations);
    current?.index.dispose();
    current = source;
    viewportEl.classList.remove('empty');
    welcome.hidden = true;
    showInfo(source, stats, performance.now() - started);
    renderAnimationControls();
    syncBar();
    addRecent(source.path);
    setWindowTitle(`${source.name} – Lumen`);
  } catch (err) {
    console.error(err);
    if (token !== loadToken) return;
    source?.index.dispose();
    const code = err?.code;
    const detail = String(err?.message || err).replace(/[\u0000-\u001f\u007f-\u009f]+/g, ' ').slice(0, 220);
    errorText.textContent = code === 'unsupported' ? t.unsupported : code === 'empty' ? t.empty : detail;
    infobar.hidden = false;
  } finally {
    clearTimeout(showTimer);
    if (token === loadToken) loading.hidden = true;
  }
}

function openFromDialog() {
  menu.hidden = true;
  openSource(() => openModelDialog(t));
}

async function loadHdri(getHdri = openHdriDialog) {
  try {
    const hdri = await getHdri();
    if (!hdri) return;
    loadingName.textContent = t.loading;
    loadingSub.textContent = '';
    loading.hidden = false;
    await viewer.loadHDRI(hdri.url, hdri.ext);
    syncPresets();
    save();
  } catch (err) {
    console.error(err);
    errorText.textContent = String(err?.message || err);
    infobar.hidden = false;
  } finally {
    loading.hidden = true;
  }
}

async function takeSnapshot() {
  if (!viewer.model) return;
  const blob = await viewer.snapshot();
  const base = (current?.name || 'Lumen').replace(/\.[^.]+$/, '');
  if (await savePng(blob, `${base}.png`)) showToast(t.snapshotSaved);
}

watchDrops(viewportEl, (on) => { drop.hidden = !on; }, (getSource, hdriPath) => {
  if (getSource) openSource(getSource);
  else if (hdriPath) loadHdri(() => hdriFromPath(hdriPath));
  else {
    errorText.textContent = t.noModelInDrop;
    infobar.hidden = false;
  }
});
watchOpenRequests((path) => openSource(() => sourceFromPath(path)));

// ---------- Keyboard ----------

window.addEventListener('keydown', (e) => {
  const typing = e.target instanceof HTMLInputElement || e.target instanceof HTMLSelectElement;
  const ctrl = e.ctrlKey || e.metaKey;
  if (ctrl && e.key.toLowerCase() === 'o') { e.preventDefault(); openFromDialog(); return; }
  if (ctrl && e.shiftKey && e.key.toLowerCase() === 's') { e.preventDefault(); takeSnapshot(); return; }
  if (ctrl && e.key === '0') { e.preventDefault(); viewer.frame(); return; }
  if (ctrl && e.key.toLowerCase() === 'i') { e.preventDefault(); setInspector(!uiState.inspector); return; }
  if (ctrl && /^[1-6]$/.test(e.key)) { e.preventDefault(); setMode(MODES[+e.key - 1]); return; }
  if (e.key === 'Escape') { menu.hidden = true; infobar.hidden = true; return; }
  if (typing || ctrl || e.altKey) return;
  if (e.key === 't' || e.key === 'T') setTurntable(!settings.turntable);
  else if (e.key === 'g' || e.key === 'G') setGrid(!settings.grid);
  else if (e.key === ' ' && viewer.animations.length) { e.preventDefault(); setPlaying(!settings.playing); }
});

renderRecent();
syncBar();

// Development-only hook for automated tests (removed from production builds).
if (import.meta.env.DEV) {
  const { sourceFromFiles } = await import('./platform.js');
  window.__lumen = {
    viewer,
    settings,
    openFiles: (files) => openSource(() => Promise.resolve(sourceFromFiles(files))),
    refresh: () => { refreshAll(); syncBar(); syncPresets(); },
  };
}
