import * as THREE from 'three';
import { OrbitControls } from 'three/addons/controls/OrbitControls.js';
import { EnvironmentManager, kelvinToColor } from './environments.js';

export const MODES = ['shaded', 'clay', 'shadedWire', 'wire', 'normals', 'uv'];

export const DEFAULTS = {
  environment: 'studio',
  envIntensity: 1,
  envRotation: 0,
  background: 'environment',
  backgroundBlur: 0.45,
  keyIntensity: 2.2,
  keyAzimuth: 35,
  keyElevation: 50,
  keyTemperature: 5600,
  fill: 0.35,
  shadows: true,
  shadowSoftness: 0.4,
  exposure: 0,
  toneMapping: 'neutral',
  bloom: 0,
  ssao: 0,
  vignette: 0,
  contrast: 0,
  saturation: 0,
  fov: 40,
  mode: 'shaded',
  turntable: false,
  grid: false,
  floor: true,
  zUp: false,
  playing: true,
  clip: -1,
  speed: 1,
};

const TONE_MAPPING = {
  neutral: THREE.NeutralToneMapping,
  aces: THREE.ACESFilmicToneMapping,
  agx: THREE.AgXToneMapping,
  linear: THREE.LinearToneMapping,
};

const darkQuery = window.matchMedia('(prefers-color-scheme: dark)');

function uvCheckerTexture() {
  const size = 512;
  const cells = 8;
  const canvas = document.createElement('canvas');
  canvas.width = canvas.height = size;
  const g = canvas.getContext('2d');
  const step = size / cells;
  g.font = `600 ${step * 0.34}px "Segoe UI", system-ui, sans-serif`;
  g.textAlign = 'center';
  g.textBaseline = 'middle';
  for (let y = 0; y < cells; y++) {
    for (let x = 0; x < cells; x++) {
      const hue = (x / cells) * 360;
      const light = (x + y) % 2 ? 72 : 48;
      g.fillStyle = `hsl(${hue} 70% ${light}%)`;
      g.fillRect(x * step, y * step, step, step);
      g.fillStyle = light > 60 ? 'rgba(0,0,0,.6)' : 'rgba(255,255,255,.85)';
      g.fillText(`${String.fromCharCode(65 + x)}${cells - y}`, x * step + step / 2, y * step + step / 2);
    }
  }
  const tex = new THREE.CanvasTexture(canvas);
  tex.colorSpace = THREE.SRGBColorSpace;
  tex.wrapS = tex.wrapT = THREE.RepeatWrapping;
  tex.anisotropy = 8;
  return tex;
}

export class Viewer extends EventTarget {
  constructor(container, settings) {
    super();
    this.s = settings;
    this.container = container;

    const r = (this.renderer = new THREE.WebGLRenderer({
      antialias: true,
      powerPreference: 'high-performance',
      stencil: false,
    }));
    r.outputColorSpace = THREE.SRGBColorSpace;
    r.shadowMap.enabled = true;
    r.shadowMap.type = THREE.PCFShadowMap;
    // Shadow maps are only re-rendered when something that casts a shadow moved.
    r.shadowMap.autoUpdate = false;
    this.maxPixelRatio = Math.min(window.devicePixelRatio || 1, 2);
    this.pixelRatio = this.maxPixelRatio;
    r.setPixelRatio(this.pixelRatio);
    r.domElement.tabIndex = 0;
    container.appendChild(r.domElement);
    this.maxAnisotropy = Math.min(8, r.capabilities.getMaxAnisotropy());

    this.scene = new THREE.Scene();
    this.camera = new THREE.PerspectiveCamera(settings.fov, 1, 0.01, 200);
    this.camera.position.set(3, 2, 4);

    const c = (this.controls = new OrbitControls(this.camera, r.domElement));
    c.enableDamping = true;
    c.dampingFactor = 0.12;
    c.screenSpacePanning = true;
    c.zoomToCursor = true;
    c.minDistance = 0.02;
    c.maxDistance = 80;
    c.target.set(0, 0.6, 0);
    c.addEventListener('change', () => this.invalidate());
    c.addEventListener('start', () => { this.interacting = true; });
    c.addEventListener('end', () => { this.interacting = false; this.invalidate(); });

    // stage (turntable) → fit (scale/offset) → axis (Z-up) → model
    this.stage = new THREE.Group();
    this.fit = new THREE.Group();
    this.axis = new THREE.Group();
    this.stage.add(this.fit);
    this.fit.add(this.axis);
    this.scene.add(this.stage);

    const key = (this.key = new THREE.DirectionalLight(0xffffff, 2));
    key.castShadow = true;
    key.shadow.mapSize.set(2048, 2048);
    Object.assign(key.shadow.camera, { left: -2.6, right: 2.6, top: 2.6, bottom: -2.6, near: 0.5, far: 16 });
    key.shadow.bias = -0.0004;
    key.shadow.normalBias = 0.02;
    key.target.position.set(0, 0.6, 0);
    this.fillLight = new THREE.DirectionalLight(0xffffff, 0.3);
    this.scene.add(key, key.target, this.fillLight);

    this.floor = new THREE.Mesh(new THREE.PlaneGeometry(40, 40), new THREE.ShadowMaterial({ opacity: 0.3 }));
    this.floor.rotation.x = -Math.PI / 2;
    this.floor.receiveShadow = true;
    this.floor.renderOrder = -1;
    this.scene.add(this.floor);

    this.envs = new EnvironmentManager(r);
    this.model = null;
    this.mixer = null;
    this.animations = [];
    this.originals = new WeakMap();
    this.overrides = {};
    this.fitRadius = 1;
    this.fitHeight = 1.2;

    this.needsFrames = 0;
    this.raf = 0;
    this.lastTs = 0;
    this.wasRunning = false;
    this.slowFrames = 0;
    this.restoreTimer = 0;
    this.tick = this.tick.bind(this);

    new ResizeObserver(() => this.resize()).observe(container);
    darkQuery.addEventListener('change', () => this.applyTheme());
    this.applyTheme();
    this.applyAll();
    this.resize();
  }

  // ---------- Render loop (on demand) ----------

  /** Requests frames; the loop stops by itself as soon as nothing moves. */
  invalidate(frames = 1) {
    this.needsFrames = Math.max(this.needsFrames, frames);
    if (!this.raf) this.raf = requestAnimationFrame(this.tick);
  }

  get animating() {
    return this.s.turntable || (this.mixer && this.s.playing);
  }

  tick(ts) {
    this.raf = 0;
    const dtMs = this.wasRunning && this.lastTs ? ts - this.lastTs : 16.7;
    const dt = Math.min(dtMs / 1000, 0.1);
    this.lastTs = ts;

    let running = this.controls.update();
    if (this.s.turntable) {
      this.stage.rotation.y += dt * 0.6;
      this.renderer.shadowMap.needsUpdate = true;
      running = true;
    }
    if (this.mixer && this.s.playing) {
      this.mixer.update(dt * this.s.speed);
      this.renderer.shadowMap.needsUpdate = true;
      running = true;
    }
    running = running || this.interacting;
    this.adaptResolution(running, dtMs);
    this.render();

    this.wasRunning = running || this.needsFrames > 1;
    if (running || --this.needsFrames > 0) {
      this.raf = requestAnimationFrame(this.tick);
    } else {
      this.needsFrames = 0;
      this.scheduleRestore();
    }
  }

  /** Lowers the pixel ratio while frames are slow and restores it when the view rests. */
  adaptResolution(running, dtMs) {
    if (!running || !this.wasRunning) { this.slowFrames = 0; return; }
    clearTimeout(this.restoreTimer);
    this.slowFrames = dtMs > 24 ? this.slowFrames + 1 : Math.max(0, this.slowFrames - 1);
    if (this.slowFrames > 8 && this.pixelRatio > 0.75) {
      this.setPixelRatio(Math.max(0.75, this.pixelRatio * 0.75));
      this.slowFrames = 0;
    }
  }

  scheduleRestore() {
    if (this.pixelRatio === this.maxPixelRatio) return;
    clearTimeout(this.restoreTimer);
    this.restoreTimer = setTimeout(() => {
      if (this.raf || this.interacting || this.animating) return;
      this.setPixelRatio(this.maxPixelRatio);
      this.invalidate();
    }, 300);
  }

  render() {
    if (this.postActive && this.post) {
      this.post.render();
    } else {
      this.renderer.render(this.scene, this.camera);
      if (this.s.mode === 'shadedWire') this.drawOverlay();
    }
  }

  /** Draws the wireframe of the model on top of the current frame. */
  drawOverlay() {
    if (!this.model) return;
    const r = this.renderer;
    const wire = this.override('overlay');
    const swapped = [];
    this.model.traverse((o) => {
      if (o.isMesh) { swapped.push(o, o.material); o.material = wire; }
    });
    r.autoClear = false;
    r.render(this.stage, this.camera);
    r.autoClear = true;
    for (let i = 0; i < swapped.length; i += 2) swapped[i].material = swapped[i + 1];
  }

  resize() {
    const w = Math.max(1, this.container.clientWidth);
    const h = Math.max(1, this.container.clientHeight);
    this.renderer.setSize(w, h, false);
    this.camera.aspect = w / h;
    this.camera.updateProjectionMatrix();
    this.post?.setSize(w, h, this.pixelRatio);
    this.invalidate();
  }

  setPixelRatio(pr) {
    this.pixelRatio = pr;
    this.renderer.setPixelRatio(pr);
    const size = this.renderer.getSize(new THREE.Vector2());
    this.post?.setSize(size.x, size.y, pr);
  }

  // ---------- Settings ----------

  applyAll() {
    this.applyEnvironment();
    this.applyLights();
    this.applyCamera();
    this.applyScene();
  }

  applyTheme() {
    const dark = darkQuery.matches;
    this.neutral = new THREE.Color(dark ? 0x262626 : 0xe9e9e9);
    this.floor.material.opacity = dark ? 0.42 : 0.24;
    if (this.grid) {
      this.scene.remove(this.grid);
      this.grid.geometry.dispose();
      this.grid.material.dispose();
    }
    this.grid = new THREE.GridHelper(8, 32, dark ? 0x6a6a6a : 0x9a9a9a, dark ? 0x3d3d3d : 0xc6c6c6);
    this.grid.material.transparent = true;
    this.grid.material.opacity = 0.7;
    this.grid.material.depthWrite = false;
    this.grid.position.y = 0.0005;
    this.grid.visible = this.s.grid;
    this.scene.add(this.grid);
    for (const k of ['wire', 'overlay']) {
      if (this.overrides[k]) this.overrides[k].color.set(dark ? 0x60cdff : 0x005fb8);
    }
    this.applyEnvironment();
  }

  applyEnvironment() {
    const s = this.s;
    const custom = s.environment === 'custom' && this.envs.custom;
    const tex = custom || this.envs.preset(s.environment === 'custom' ? 'studio' : s.environment);
    const rot = THREE.MathUtils.degToRad(s.envRotation);
    const sc = this.scene;
    sc.environment = tex;
    sc.environmentIntensity = s.envIntensity;
    sc.environmentRotation.set(0, rot, 0);
    if (s.background === 'environment') {
      sc.background = tex;
      sc.backgroundBlurriness = s.backgroundBlur;
      sc.backgroundIntensity = s.envIntensity;
      sc.backgroundRotation.set(0, rot, 0);
    } else {
      sc.background = this.neutral;
    }
    this.invalidate();
  }

  async loadHDRI(url, ext) {
    await this.envs.loadHDRI(url, ext);
    this.s.environment = 'custom';
    this.applyEnvironment();
  }

  applyLights() {
    const s = this.s;
    const az = THREE.MathUtils.degToRad(s.keyAzimuth);
    const el = THREE.MathUtils.degToRad(s.keyElevation);
    const dir = new THREE.Vector3(Math.sin(az) * Math.cos(el), Math.sin(el), Math.cos(az) * Math.cos(el));
    this.key.position.copy(this.key.target.position).addScaledVector(dir, 7);
    this.key.intensity = s.keyIntensity;
    kelvinToColor(s.keyTemperature, this.key.color);
    this.key.castShadow = s.shadows;
    this.key.shadow.radius = 1 + s.shadowSoftness * 7;
    this.fillLight.position.set(-dir.x * 6, 2.5, -dir.z * 6);
    this.fillLight.intensity = s.fill;
    this.floor.visible = s.floor && s.shadows;
    this.renderer.shadowMap.needsUpdate = true;
    this.invalidate();
  }

  applyCamera() {
    const s = this.s;
    this.renderer.toneMapping = TONE_MAPPING[s.toneMapping] ?? THREE.NeutralToneMapping;
    this.renderer.toneMappingExposure = Math.pow(2, s.exposure);
    if (this.camera.fov !== s.fov) {
      this.camera.fov = s.fov;
      this.camera.updateProjectionMatrix();
    }
    this.updatePost();
    this.invalidate();
  }

  applyScene() {
    this.grid.visible = this.s.grid;
    this.applyLights();
    this.applyMode();
  }

  updatePost() {
    const s = this.s;
    const need = s.bloom > 0 || s.ssao > 0 || s.vignette > 0 || s.contrast !== 0 || s.saturation !== 0;
    this.postActive = need;
    if (need && !this.post && !this.postLoading) {
      // The composer and its shaders are fetched and compiled only when first needed.
      this.postLoading = import('./postfx.js').then(({ PostFX }) => {
        this.post = new PostFX(this.renderer, this.scene, this.camera, () => this.drawOverlay());
        const size = this.renderer.getSize(new THREE.Vector2());
        this.post.setSize(size.x, size.y, this.pixelRatio);
        this.updatePost();
      });
    }
    this.post?.update(s, s.mode === 'shadedWire');
    this.invalidate();
  }

  override(kind) {
    let m = this.overrides[kind];
    if (m) return m;
    const dark = darkQuery.matches;
    switch (kind) {
      case 'clay':
        m = new THREE.MeshStandardMaterial({ color: 0xc8c4bf, roughness: 0.62, metalness: 0, side: THREE.DoubleSide });
        break;
      case 'wire':
        m = new THREE.MeshBasicMaterial({ color: dark ? 0x60cdff : 0x005fb8, wireframe: true });
        break;
      case 'overlay':
        m = new THREE.MeshBasicMaterial({
          color: dark ? 0x60cdff : 0x005fb8, wireframe: true, transparent: true, opacity: 0.55, depthFunc: THREE.LessEqualDepth,
        });
        break;
      case 'normals':
        m = new THREE.MeshNormalMaterial({ side: THREE.DoubleSide });
        break;
      case 'uv':
        m = new THREE.MeshBasicMaterial({ map: uvCheckerTexture(), side: THREE.DoubleSide });
        break;
    }
    this.overrides[kind] = m;
    return m;
  }

  applyMode() {
    const mode = this.s.mode;
    const over = ['clay', 'wire', 'normals', 'uv'].includes(mode) ? this.override(mode) : null;
    this.model?.traverse((o) => {
      if (!o.isMesh) return;
      if (!this.originals.has(o)) this.originals.set(o, o.material);
      o.material = over || this.originals.get(o);
    });
    this.updatePost();
    this.renderer.shadowMap.needsUpdate = true;
    this.invalidate();
  }

  setTurntable(on) {
    this.s.turntable = on;
    if (!on) this.renderer.shadowMap.needsUpdate = true;
    this.invalidate();
  }

  setPlaying(on) {
    this.s.playing = on;
    this.invalidate();
  }

  // ---------- Model ----------

  /** Installs a freshly loaded model and returns its statistics. */
  setModel(object, animations) {
    this.clearModel();
    const stats = { vertices: 0, triangles: 0, points: 0, meshes: 0, materials: 0, textures: 0 };
    const materials = new Set();
    const textures = new Set();
    object.traverse((o) => {
      if (o.isMesh || o.isPoints || o.isLine) {
        const pos = o.geometry?.attributes?.position;
        const count = pos ? pos.count : 0;
        const instances = o.isInstancedMesh ? o.count : 1;
        if (o.isMesh) {
          stats.meshes++;
          stats.vertices += count * instances;
          stats.triangles += ((o.geometry.index ? o.geometry.index.count : count) / 3) * instances;
          o.castShadow = true;
          o.receiveShadow = true;
          if (o.isSkinnedMesh) o.frustumCulled = false;
        } else if (o.isPoints) {
          stats.points += count;
        }
        for (const m of [].concat(o.material || [])) {
          materials.add(m);
          for (const k in m) {
            const v = m[k];
            if (v && v.isTexture && !textures.has(v)) {
              textures.add(v);
              v.anisotropy = this.maxAnisotropy;
            }
          }
        }
      }
    });
    stats.materials = materials.size;
    stats.textures = textures.size;

    this.model = object;
    this.animations = animations;
    this.axis.add(object);
    this.stage.rotation.y = 0;
    if (animations.length) {
      this.mixer = new THREE.AnimationMixer(object);
      this.playClip(this.s.clip);
      this.mixer.update(0);
    }
    this.precise = stats.vertices + stats.points < 4e6;
    // Point size in scene units (the model is scaled to 2 units): dense clouds get finer points.
    if (stats.points) {
      const size = Math.min(0.03, Math.max(0.006, 2.2 / Math.sqrt(stats.points)));
      object.traverse((o) => {
        if (!o.isPoints) return;
        o.material.size = size;
        o.material.sizeAttenuation = true;
        if (!o.material.vertexColors) o.material.color.set(0x7d8fa3);
      });
    }
    this.fitModel();
    stats.size = this.size.clone();
    this.applyMode();
    this.frame();
    this.renderer.shadowMap.needsUpdate = true;
    this.invalidate(2);
    return stats;
  }

  playClip(index) {
    if (!this.mixer) return;
    this.s.clip = index;
    this.mixer.stopAllAction();
    const clips = index >= 0 && this.animations[index] ? [this.animations[index]] : this.animations;
    for (const clip of clips) this.mixer.clipAction(clip).play();
    this.invalidate();
  }

  /** Scales the model to a height-independent size of 2 units and puts it on the floor. */
  fitModel() {
    if (!this.model) return;
    this.axis.rotation.set(this.s.zUp ? -Math.PI / 2 : 0, 0, 0);
    this.fit.position.set(0, 0, 0);
    this.fit.scale.setScalar(1);
    const turn = this.stage.rotation.y;
    this.stage.rotation.y = 0;
    this.stage.updateMatrixWorld(true);
    // Only visible geometry counts; hidden helper objects must not shrink the model.
    const box = new THREE.Box3();
    const part = new THREE.Box3();
    this.axis.traverseVisible((o) => {
      if ((o.isMesh || o.isPoints || o.isLine) && o.geometry) {
        part.makeEmpty();
        part.expandByObject(o, this.precise);
        box.union(part);
      }
    });
    this.stage.rotation.y = turn;
    if (box.isEmpty()) throw Object.assign(new Error('empty'), { code: 'empty' });
    const size = box.getSize(new THREE.Vector3());
    const max = Math.max(size.x, size.y, size.z) || 1;
    const k = 2 / max;
    const center = box.getCenter(new THREE.Vector3());
    this.fit.scale.setScalar(k);
    this.fit.position.set(-center.x * k, -box.min.y * k, -center.z * k);
    this.size = size;
    this.fitHeight = size.y * k;
    this.fitRadius = Math.max(0.05, (size.length() * k) / 2);
    this.key.target.position.set(0, this.fitHeight / 2, 0);
    this.applyLights();
  }

  setZUp(on) {
    this.s.zUp = on;
    if (!this.model) return;
    this.fitModel();
    this.frame();
  }

  /** Puts the camera at a three-quarter view that shows the whole model. */
  frame() {
    const cam = this.camera;
    const vfov = THREE.MathUtils.degToRad(cam.fov);
    const hfov = 2 * Math.atan(Math.tan(vfov / 2) * cam.aspect);
    const dist = (this.fitRadius / Math.sin(Math.min(vfov, hfov) / 2)) * 1.08;
    const target = new THREE.Vector3(0, this.fitHeight / 2, 0);
    const dir = new THREE.Vector3(0.85, 0.5, 1.35).normalize();
    cam.position.copy(target).addScaledVector(dir, dist);
    cam.near = Math.max(0.002, dist / 300);
    cam.far = dist * 40 + 40;
    cam.updateProjectionMatrix();
    this.controls.target.copy(target);
    this.controls.update();
    this.invalidate();
  }

  clearModel() {
    if (!this.model) return;
    this.mixer?.stopAllAction();
    this.mixer = null;
    this.animations = [];
    this.axis.remove(this.model);
    const textures = new Set();
    const overrides = new Set(Object.values(this.overrides));
    this.model.traverse((o) => {
      o.geometry?.dispose();
      const mats = [].concat(this.originals.get(o) ?? o.material ?? []);
      for (const m of mats) {
        if (overrides.has(m)) continue;
        for (const k in m) {
          const v = m[k];
          if (v && v.isTexture) textures.add(v);
        }
        m.dispose?.();
      }
      o.skeleton?.dispose();
    });
    for (const t of textures) {
      t.source?.data?.close?.();
      t.dispose();
    }
    this.model = null;
    this.originals = new WeakMap();
    this.renderer.shadowMap.needsUpdate = true;
    this.invalidate();
  }

  /** Renders the current view at about twice the screen resolution and returns a PNG blob. */
  async snapshot() {
    const r = this.renderer;
    const size = r.getSize(new THREE.Vector2());
    const prev = this.pixelRatio;
    const limit = Math.min(r.capabilities.maxTextureSize, 8192) / Math.max(size.x, size.y);
    this.setPixelRatio(Math.min(this.maxPixelRatio * 2, limit));
    r.shadowMap.needsUpdate = true;
    this.render();
    const blob = await new Promise((resolve) => r.domElement.toBlob(resolve, 'image/png'));
    this.setPixelRatio(prev);
    this.invalidate();
    return blob;
  }
}
