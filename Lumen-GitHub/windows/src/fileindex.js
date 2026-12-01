// Maps the files next to a model (textures, .bin, .mtl …) to URLs the loaders can fetch.
// Loaders only ever see virtual URLs like "lumen-model/textures/wood.png"; the
// LoadingManager URL modifier turns them into asset-protocol URLs (Tauri) or blob URLs
// (browser). If an exact relative path is missing, the file name alone is matched, which
// rescues FBX/OBJ files that still point at absolute paths on the author's machine.

export const VIRTUAL = 'lumen-model/';

function normalize(rel) {
  const out = [];
  for (const part of rel.replace(/\\/g, '/').split('/')) {
    if (!part || part === '.') continue;
    if (part === '..') out.pop();
    else out.push(part);
  }
  return out.join('/');
}

function decode(s) {
  try { return decodeURIComponent(s); } catch { return s; }
}

const basename = (p) => p.slice(p.lastIndexOf('/') + 1);

export class FileIndex {
  /**
   * @param {{rel: string, resolve: () => string}[]} entries
   * @param {string} mainRel relative path of the model file
   */
  constructor(entries, mainRel) {
    this.byPath = new Map();
    this.byName = new Map();
    this.blobUrls = [];
    for (const e of entries) {
      const rel = normalize(e.rel);
      const key = rel.toLowerCase();
      this.byPath.set(key, e);
      const name = basename(key);
      if (!this.byName.has(name)) this.byName.set(name, e);
    }
    this.mainRel = normalize(mainRel);
    this.cache = new Map();
  }

  get mainUrl() { return VIRTUAL + this.mainRel; }

  get baseUrl() {
    const i = this.mainRel.lastIndexOf('/');
    return VIRTUAL + (i >= 0 ? this.mainRel.slice(0, i + 1) : '');
  }

  modify = (url) => {
    const i = url.indexOf(VIRTUAL);
    if (i < 0) return url;
    const rel = normalize(decode(url.slice(i + VIRTUAL.length).split(/[?#]/)[0]));
    const key = rel.toLowerCase();
    let resolved = this.cache.get(key);
    if (resolved === undefined) {
      const entry = this.byPath.get(key) ?? this.byName.get(basename(key));
      resolved = entry ? entry.resolve() : null;
      this.cache.set(key, resolved);
    }
    return resolved ?? url;
  };

  /** Browser mode: creates blob URLs lazily and remembers them for cleanup. */
  static fromFiles(files, mainRel) {
    const urls = [];
    const index = new FileIndex(files.map(({ rel, file }) => ({
      rel,
      resolve: () => {
        const u = URL.createObjectURL(file);
        urls.push(u);
        return u;
      },
    })), mainRel);
    index.blobUrls = urls;
    return index;
  }

  dispose() {
    for (const u of this.blobUrls) URL.revokeObjectURL(u);
    this.blobUrls.length = 0;
  }
}
