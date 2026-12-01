import * as THREE from 'three';

// Procedural HDR environments. Each preset is a tiny scene (sky gradient plus emissive
// panels with values far above 1.0) that is baked once into a prefiltered PMREM cube map.
// Nothing is downloaded and every preset is generated only when it is first used.

export const PRESETS = ['studio', 'softbox', 'daylight', 'sunset', 'neon', 'overcast'];

// CSS previews for the preset buttons (cheap, no extra GPU work).
export const SWATCHES = {
  studio: 'radial-gradient(ellipse at 50% 0%, #d9d9d9 0%, #5d5d5d 35%, #1f1f1f 75%)',
  softbox: 'radial-gradient(ellipse at 50% 10%, #ffffff 0%, #e9e9e9 45%, #9d9d9d 100%)',
  daylight: 'linear-gradient(#3b78e7 0%, #9cc3f5 52%, #d7e6f7 55%, #6b6156 58%, #3d3731 100%)',
  sunset: 'linear-gradient(#1b1f4d 0%, #7b3f6e 35%, #ff8a3c 54%, #2a1a17 58%, #160f0e 100%)',
  neon: 'linear-gradient(90deg, #ff2fc0 0%, #2a0f2f 22%, #0b0b12 50%, #0d2232 78%, #24d8ff 100%)',
  overcast: 'linear-gradient(#f2f4f6 0%, #d7dadf 52%, #b5b8bc 55%, #57585a 100%)',
};

const SKY_VERT = /* glsl */ `
  varying vec3 vDir;
  void main() {
    vDir = normalize(position);
    gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0);
  }`;

const SKY_FRAG = /* glsl */ `
  uniform vec3 top;
  uniform vec3 horizon;
  uniform vec3 bottom;
  uniform float sharpness;
  varying vec3 vDir;
  void main() {
    float y = normalize(vDir).y;
    vec3 c = y > 0.0
      ? mix(horizon, top, pow(y, sharpness))
      : mix(horizon, bottom, pow(-y, 0.45));
    gl_FragColor = vec4(c, 1.0);
  }`;

const rgb = (r, g, b, s = 1) => new THREE.Color(r * s, g * s, b * s);

function sky(top, horizon, bottom, sharpness = 0.7) {
  const mat = new THREE.ShaderMaterial({
    uniforms: {
      top: { value: top }, horizon: { value: horizon }, bottom: { value: bottom },
      sharpness: { value: sharpness },
    },
    vertexShader: SKY_VERT,
    fragmentShader: SKY_FRAG,
    side: THREE.BackSide,
    depthWrite: false,
  });
  return new THREE.Mesh(new THREE.SphereGeometry(40, 48, 24), mat);
}

function panel(w, h, position, color, lookAt = new THREE.Vector3()) {
  const mesh = new THREE.Mesh(
    new THREE.PlaneGeometry(w, h),
    new THREE.MeshBasicMaterial({ color, side: THREE.DoubleSide, toneMapped: false }),
  );
  mesh.position.copy(position);
  mesh.lookAt(lookAt);
  return mesh;
}

function sun(direction, radius, color) {
  const mesh = new THREE.Mesh(
    new THREE.SphereGeometry(radius, 24, 12),
    new THREE.MeshBasicMaterial({ color, toneMapped: false }),
  );
  mesh.position.copy(direction.clone().normalize().multiplyScalar(34));
  return mesh;
}

const v = (x, y, z) => new THREE.Vector3(x, y, z);

function buildScene(id) {
  const s = new THREE.Scene();
  switch (id) {
    case 'studio':
      s.add(sky(rgb(0.2, 0.2, 0.21), rgb(0.08, 0.08, 0.085), rgb(0.03, 0.03, 0.03), 0.8));
      s.add(panel(10, 10, v(0, 18, 6), rgb(1, 0.97, 0.93, 9)));
      s.add(panel(3, 16, v(-17, 5, -7), rgb(0.95, 0.97, 1, 5)));
      s.add(panel(3, 16, v(17, 5, -5), rgb(1, 0.98, 0.95, 3.2)));
      s.add(panel(12, 5, v(0, 3, 18), rgb(1, 1, 1, 0.9)));
      break;
    case 'softbox':
      s.add(sky(rgb(1, 1, 1, 1.05), rgb(0.86, 0.86, 0.87), rgb(0.5, 0.5, 0.5), 0.6));
      s.add(panel(20, 20, v(0, 22, 0), rgb(1, 1, 1, 3.2), v(0, 0, 0)));
      s.add(panel(14, 9, v(0, 6, 20), rgb(1, 1, 1, 1.8)));
      break;
    case 'daylight':
      s.add(sky(rgb(0.2, 0.42, 0.95, 1.4), rgb(0.78, 0.87, 1.0, 1.35), rgb(0.33, 0.29, 0.25, 0.55), 0.55));
      s.add(sun(v(0.55, 0.62, 0.35), 1.7, rgb(1, 0.95, 0.86, 220)));
      break;
    case 'sunset':
      s.add(sky(rgb(0.09, 0.11, 0.34), rgb(1.5, 0.58, 0.26), rgb(0.12, 0.07, 0.06), 0.45));
      s.add(sun(v(-0.82, 0.07, -0.56), 2.2, rgb(1, 0.55, 0.24, 120)));
      break;
    case 'neon':
      s.add(sky(rgb(0.02, 0.02, 0.04), rgb(0.04, 0.03, 0.06), rgb(0.01, 0.01, 0.012), 0.8));
      s.add(panel(1.6, 22, v(-16, 4, 6), rgb(1, 0.12, 0.75, 7)));
      s.add(panel(1.6, 22, v(16, 4, -5), rgb(0.1, 0.8, 1, 7)));
      s.add(panel(14, 1.4, v(0, 18, -8), rgb(0.55, 0.25, 1, 4)));
      break;
    case 'overcast':
    default:
      s.add(sky(rgb(1.15, 1.17, 1.2), rgb(0.86, 0.88, 0.91), rgb(0.3, 0.3, 0.3), 0.5));
      break;
  }
  return s;
}

function disposeScene(scene) {
  scene.traverse((o) => {
    if (o.isMesh) {
      o.geometry.dispose();
      o.material.dispose();
    }
  });
}

export class EnvironmentManager {
  constructor(renderer) {
    this.renderer = renderer;
    this.pmrem = new THREE.PMREMGenerator(renderer);
    this.cache = new Map();
    this.custom = null;
  }

  /** Returns the prefiltered environment texture of a preset (baked on first use). */
  preset(id) {
    let tex = this.cache.get(id);
    if (!tex) {
      const scene = buildScene(id);
      tex = this.pmrem.fromScene(scene, 0.035, 0.1, 100).texture;
      disposeScene(scene);
      this.cache.set(id, tex);
    }
    return tex;
  }

  /** Loads an .hdr or .exr panorama from a URL and returns its PMREM texture. */
  async loadHDRI(url, ext) {
    let texture;
    if (ext === 'exr') {
      const { EXRLoader } = await import('three/addons/loaders/EXRLoader.js');
      texture = await new EXRLoader().loadAsync(url);
    } else {
      const { HDRLoader } = await import('three/addons/loaders/HDRLoader.js');
      texture = await new HDRLoader().loadAsync(url);
    }
    texture.mapping = THREE.EquirectangularReflectionMapping;
    const env = this.pmrem.fromEquirectangular(texture).texture;
    texture.dispose();
    if (this.custom) this.custom.dispose();
    this.custom = env;
    return env;
  }
}

/** Approximate black-body colour for a temperature in Kelvin (Tanner Helland's fit). */
export function kelvinToColor(kelvin, target = new THREE.Color()) {
  const t = kelvin / 100;
  let r, g, b;
  if (t <= 66) {
    r = 255;
    g = 99.4708025861 * Math.log(t) - 161.1195681661;
    b = t <= 19 ? 0 : 138.5177312231 * Math.log(t - 10) - 305.0447927307;
  } else {
    r = 329.698727446 * Math.pow(t - 60, -0.1332047592);
    g = 288.1221695283 * Math.pow(t - 60, -0.0755148492);
    b = 255;
  }
  const c = (x) => Math.min(255, Math.max(0, x)) / 255;
  return target.setRGB(c(r), c(g), c(b), THREE.SRGBColorSpace);
}
