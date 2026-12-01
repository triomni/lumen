import { FileIndex } from './fileindex.js';
import { EXTENSIONS, HDRI_EXTENSIONS, extOf } from './loaders.js';

// One API for the desktop app (Tauri) and the plain browser build used for testing.

export const isTauri = '__TAURI_INTERNALS__' in window;
export const isWindows = /Windows/.test(navigator.userAgent);

let tauri;
async function api() {
  if (!tauri) {
    const [core, event, webview, dialog] = await Promise.all([
      import('@tauri-apps/api/core'),
      import('@tauri-apps/api/event'),
      import('@tauri-apps/api/webview'),
      import('@tauri-apps/plugin-dialog'),
    ]);
    tauri = { core, event, webview, dialog };
  }
  return tauri;
}

const isModel = (name) => EXTENSIONS.includes(extOf(name));

/**
 * A model ready to load: { name, ext, size, path?, index: FileIndex }.
 * In the app the folder of the model is opened up for the asset protocol and indexed
 * once in Rust, so textures and buffers are streamed straight from disk.
 */
export async function sourceFromPath(path) {
  const { core } = await api();
  const info = await core.invoke('open_model', { path });
  const entries = info.files.map((rel) => ({
    rel,
    resolve: () => core.convertFileSrc(info.dir + info.sep + rel.split('/').join(info.sep)),
  }));
  return {
    name: info.name,
    ext: extOf(info.name),
    size: info.size,
    path,
    index: new FileIndex(entries, info.name),
  };
}

/** Browser: builds a source from dropped/selected files (the first model wins). */
export function sourceFromFiles(files) {
  const list = files.map((f) => ({ rel: f.rel || f.file.webkitRelativePath || f.file.name, file: f.file }));
  const main = list.find((f) => extOf(f.rel) === 'gltf' || extOf(f.rel) === 'glb') || list.find((f) => isModel(f.rel));
  if (!main) return null;
  return {
    name: main.file.name,
    ext: extOf(main.rel),
    size: main.file.size,
    index: FileIndex.fromFiles(list, main.rel),
  };
}

function pickFiles(accept, multiple = true) {
  return new Promise((resolve) => {
    const input = document.createElement('input');
    input.type = 'file';
    input.multiple = multiple;
    input.accept = accept.map((e) => `.${e}`).join(',');
    input.onchange = () => resolve([...input.files].map((file) => ({ file })));
    input.oncancel = () => resolve([]);
    input.click();
  });
}

/** Shows the open dialog. Returns a source or null. */
export async function openModelDialog(t) {
  if (isTauri) {
    const { dialog } = await api();
    const path = await dialog.open({
      multiple: false,
      directory: false,
      filters: [{ name: t.openModel.replace(' …', ''), extensions: EXTENSIONS }],
    });
    return path ? sourceFromPath(path) : null;
  }
  // In the browser the user may select the model together with its textures.
  const files = await pickFiles([...EXTENSIONS, 'bin', 'mtl', 'png', 'jpg', 'jpeg', 'webp', 'ktx2', 'tga', 'bmp']);
  return files.length ? sourceFromFiles(files) : null;
}

/** Shows the open dialog for an HDR panorama. Returns { url, ext } or null. */
export async function openHdriDialog() {
  if (isTauri) {
    const { dialog, core } = await api();
    const path = await dialog.open({ multiple: false, filters: [{ name: 'HDR', extensions: HDRI_EXTENSIONS }] });
    return path ? hdriFromPath(path) : null;
  }
  const [f] = await pickFiles(HDRI_EXTENSIONS, false);
  return f ? { url: URL.createObjectURL(f.file), ext: extOf(f.file.name) } : null;
}

/** Saves a PNG snapshot. The bytes go to Rust as a raw IPC body (no JSON encoding). */
export async function savePng(blob, suggestedName) {
  if (isTauri) {
    const { dialog, core } = await api();
    const path = await dialog.save({ defaultPath: suggestedName, filters: [{ name: 'PNG', extensions: ['png'] }] });
    if (!path) return false;
    const bytes = new Uint8Array(await blob.arrayBuffer());
    await core.invoke('save_file', bytes, { headers: { path: encodeURIComponent(path) } });
    return true;
  }
  const a = document.createElement('a');
  a.href = URL.createObjectURL(blob);
  a.download = suggestedName;
  a.click();
  setTimeout(() => URL.revokeObjectURL(a.href), 1000);
  return true;
}

async function filesFromDataTransfer(dt) {
  const out = [];
  const walk = async (entry, prefix) => {
    if (entry.isFile) {
      const file = await new Promise((res, rej) => entry.file(res, rej));
      out.push({ file, rel: prefix + file.name });
    } else if (entry.isDirectory) {
      const reader = entry.createReader();
      let batch;
      do {
        batch = await new Promise((res, rej) => reader.readEntries(res, rej));
        for (const e of batch) await walk(e, `${prefix}${entry.name}/`);
      } while (batch.length);
    }
  };
  const entries = [...dt.items].map((i) => i.webkitGetAsEntry?.()).filter(Boolean);
  if (entries.length) for (const e of entries) await walk(e, '');
  else for (const file of dt.files) out.push({ file, rel: file.name });
  return out;
}

/**
 * Drag and drop. Calls onHover(true/false) and onDrop(source | null).
 * In the app Tauri delivers real file paths; in the browser the File objects are used.
 */
export async function watchDrops(target, onHover, onDrop) {
  if (isTauri) {
    const { webview } = await api();
    await webview.getCurrentWebview().onDragDropEvent(async (e) => {
      const p = e.payload;
      if (p.type === 'enter' || p.type === 'over') onHover(true);
      else if (p.type === 'leave') onHover(false);
      else if (p.type === 'drop') {
        onHover(false);
        const path = p.paths.find(isModel);
        onDrop(path ? () => sourceFromPath(path) : null, p.paths.find((x) => HDRI_EXTENSIONS.includes(extOf(x))));
      }
    });
    return;
  }
  let depth = 0;
  target.addEventListener('dragenter', (e) => { e.preventDefault(); if (depth++ === 0) onHover(true); });
  target.addEventListener('dragover', (e) => e.preventDefault());
  target.addEventListener('dragleave', () => { if (--depth === 0) onHover(false); });
  target.addEventListener('drop', async (e) => {
    e.preventDefault();
    depth = 0;
    onHover(false);
    const files = await filesFromDataTransfer(e.dataTransfer);
    const source = sourceFromFiles(files);
    onDrop(source ? () => Promise.resolve(source) : null, null);
  });
}

/** Model passed on the command line ("Open with"), plus files from later launches. */
export async function watchOpenRequests(onPath) {
  if (!isTauri) return;
  const { core, event } = await api();
  await event.listen('open-file', (e) => onPath(e.payload));
  const first = await core.invoke('take_initial_file');
  if (first) onPath(first);
}

/** App only: makes a single HDR file readable and returns { url, ext }. */
export async function hdriFromPath(path) {
  const { core } = await api();
  await core.invoke('allow_file', { path });
  return { url: core.convertFileSrc(path), ext: extOf(path) };
}

export async function setWindowTitle(title) {
  document.title = title;
  if (!isTauri) return;
  const { getCurrentWindow } = await import('@tauri-apps/api/window');
  await getCurrentWindow().setTitle(title);
}
