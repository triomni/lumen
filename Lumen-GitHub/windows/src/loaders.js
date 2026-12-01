import * as THREE from 'three';

// Every loader is imported on demand, so the start-up bundle only contains the renderer.

export const FORMATS = {
  glb: 'gltf', gltf: 'gltf',
  fbx: 'fbx',
  obj: 'obj',
  stl: 'stl',
  ply: 'ply',
  dae: 'dae',
  '3mf': '3mf',
  '3ds': '3ds',
  usdz: 'usd', usd: 'usd', usda: 'usd', usdc: 'usd',
  off: 'off',
  wrl: 'vrml', vrml: 'vrml',
  amf: 'amf',
  vtk: 'vtk', vtp: 'vtk',
  pcd: 'pcd',
  xyz: 'xyz',
  lwo: 'lwo',
  kmz: 'kmz',
};

export const FORMAT_NAMES = {
  gltf: 'glTF 2.0', fbx: 'Autodesk FBX', obj: 'Wavefront OBJ', stl: 'STL', ply: 'Stanford PLY',
  dae: 'COLLADA', '3mf': '3D Manufacturing Format', '3ds': '3D Studio', usd: 'Universal Scene Description',
  off: 'Object File Format', vrml: 'VRML', amf: 'Additive Manufacturing File', vtk: 'VTK',
  pcd: 'Point Cloud Data', xyz: 'XYZ point cloud', lwo: 'LightWave Object', kmz: 'KMZ (COLLADA)',
};

export const EXTENSIONS = Object.keys(FORMATS);
export const HDRI_EXTENSIONS = ['hdr', 'exr'];

export const extOf = (name) => {
  const i = name.lastIndexOf('.');
  return i < 0 ? '' : name.slice(i + 1).toLowerCase();
};

const defaultMaterial = (vertexColors = false) => new THREE.MeshStandardMaterial({
  color: vertexColors ? 0xffffff : 0xc4c4c4,
  roughness: 0.55,
  metalness: 0.05,
  side: THREE.DoubleSide,
  vertexColors,
});

function meshFromGeometry(geometry) {
  if (!geometry.attributes.normal) geometry.computeVertexNormals();
  return new THREE.Mesh(geometry, defaultMaterial(!!geometry.attributes.color));
}

function pointsFromGeometry(geometry) {
  return new THREE.Points(geometry, new THREE.PointsMaterial({
    size: 1,
    sizeAttenuation: true,
    vertexColors: !!geometry.attributes.color,
    color: 0xffffff,
  }));
}

// Decoders for compressed glTF are created once and shared.
let draco, ktx2, meshopt;
async function gltfDecoders(renderer) {
  if (!draco) {
    const [{ DRACOLoader }, { KTX2Loader }, { MeshoptDecoder }] = await Promise.all([
      import('three/addons/loaders/DRACOLoader.js'),
      import('three/addons/loaders/KTX2Loader.js'),
      import('three/addons/libs/meshopt_decoder.module.js'),
    ]);
    // three.js bundles the Draco and Basis decoders itself; they are fetched on first use.
    draco = new DRACOLoader();
    ktx2 = new KTX2Loader().detectSupport(renderer);
    meshopt = MeshoptDecoder;
  }
  return { draco, ktx2, meshopt };
}

function parseOFF(text) {
  const lines = [];
  for (const raw of text.split(/\r?\n/)) {
    const line = raw.replace(/#.*/, '').trim();
    if (line) lines.push(line);
  }
  let header = lines.shift() || '';
  const keyword = header.match(/^[A-Z]*OFF/)?.[0];
  if (!keyword) throw new Error('Not an OFF file');
  const hasColor = keyword.includes('C');
  const hasNormal = keyword.includes('N');
  let rest = header.slice(keyword.length).trim();
  const counts = (rest || lines.shift()).split(/\s+/).map(Number);
  const [nv, nf] = counts;
  const verts = new Float32Array(nv * 3);
  const vcols = hasColor ? new Float32Array(nv * 3) : null;
  for (let i = 0; i < nv; i++) {
    const n = lines[i].split(/\s+/).map(Number);
    verts.set(n.slice(0, 3), i * 3);
    if (vcols) {
      let c = n.slice(hasNormal ? 6 : 3, (hasNormal ? 6 : 3) + 3);
      if (c.some((x) => x > 1)) c = c.map((x) => x / 255);
      vcols.set(c, i * 3);
    }
  }
  const index = [];
  const faceColors = [];
  for (let f = 0; f < nf; f++) {
    const n = lines[nv + f].split(/\s+/).map(Number);
    const k = n[0];
    const ids = n.slice(1, 1 + k);
    const extra = n.slice(1 + k, 4 + k);
    for (let j = 1; j + 1 < k; j++) {
      index.push(ids[0], ids[j], ids[j + 1]);
      if (extra.length === 3) faceColors.push(extra.some((x) => x > 1) ? extra.map((x) => x / 255) : extra);
    }
  }
  let geometry = new THREE.BufferGeometry();
  geometry.setAttribute('position', new THREE.BufferAttribute(verts, 3));
  if (vcols) geometry.setAttribute('color', new THREE.BufferAttribute(vcols, 3));
  geometry.setIndex(index);
  if (faceColors.length && faceColors.length * 3 === index.length) {
    geometry = geometry.toNonIndexed();
    const cols = new Float32Array(index.length * 3);
    faceColors.forEach((c, t) => { for (let j = 0; j < 3; j++) cols.set(c, (t * 3 + j) * 3); });
    geometry.setAttribute('color', new THREE.BufferAttribute(cols, 3));
  }
  geometry.computeVertexNormals();
  return geometry;
}

/**
 * Loads a model through the given FileIndex.
 * @returns {Promise<{object: THREE.Object3D, animations: THREE.AnimationClip[]}>}
 */
export async function loadModel(index, ext, renderer, onProgress) {
  const kind = FORMATS[ext];
  if (!kind) throw Object.assign(new Error('unsupported'), { code: 'unsupported' });

  const manager = new THREE.LoadingManager();
  manager.setURLModifier(index.modify);
  const url = index.mainUrl;
  const base = index.baseUrl;

  switch (kind) {
    case 'gltf': {
      const [{ GLTFLoader }, dec] = await Promise.all([import('three/addons/loaders/GLTFLoader.js'), gltfDecoders(renderer)]);
      const loader = new GLTFLoader(manager).setDRACOLoader(dec.draco).setKTX2Loader(dec.ktx2).setMeshoptDecoder(dec.meshopt);
      const gltf = await loader.loadAsync(url, onProgress);
      return { object: gltf.scene || gltf.scenes[0], animations: gltf.animations || [] };
    }
    case 'fbx': {
      const { FBXLoader } = await import('three/addons/loaders/FBXLoader.js');
      const object = await new FBXLoader(manager).loadAsync(url, onProgress);
      return { object, animations: object.animations || [] };
    }
    case 'obj': {
      const [{ OBJLoader }, { MTLLoader }] = await Promise.all([
        import('three/addons/loaders/OBJLoader.js'),
        import('three/addons/loaders/MTLLoader.js'),
      ]);
      const text = await new THREE.FileLoader(manager).loadAsync(url, onProgress);
      const loader = new OBJLoader(manager);
      const libs = [...text.matchAll(/^\s*mtllib\s+(.+?)\s*$/gm)].map((m) => m[1]);
      for (const lib of libs.slice(0, 1)) {
        try {
          const materials = await new MTLLoader(manager).loadAsync(base + lib);
          materials.preload();
          loader.setMaterials(materials);
        } catch { /* a missing .mtl only costs the materials */ }
      }
      return { object: loader.parse(text), animations: [] };
    }
    case 'stl': {
      const { STLLoader } = await import('three/addons/loaders/STLLoader.js');
      const geometry = await new STLLoader(manager).loadAsync(url, onProgress);
      const mesh = meshFromGeometry(geometry);
      if (geometry.hasColors) mesh.material.vertexColors = true;
      return { object: mesh, animations: [] };
    }
    case 'ply': {
      const { PLYLoader } = await import('three/addons/loaders/PLYLoader.js');
      const geometry = await new PLYLoader(manager).loadAsync(url, onProgress);
      return { object: geometry.index ? meshFromGeometry(geometry) : pointsFromGeometry(geometry), animations: [] };
    }
    case 'dae': {
      const { ColladaLoader } = await import('three/addons/loaders/ColladaLoader.js');
      const collada = await new ColladaLoader(manager).loadAsync(url, onProgress);
      return { object: collada.scene, animations: collada.scene.animations || [] };
    }
    case '3mf': {
      const { ThreeMFLoader } = await import('three/addons/loaders/3MFLoader.js');
      return { object: await new ThreeMFLoader(manager).loadAsync(url, onProgress), animations: [] };
    }
    case '3ds': {
      const { TDSLoader } = await import('three/addons/loaders/TDSLoader.js');
      const loader = new TDSLoader(manager);
      loader.setResourcePath(base);
      return { object: await loader.loadAsync(url, onProgress), animations: [] };
    }
    case 'usd': {
      const { USDLoader } = await import('three/addons/loaders/USDLoader.js');
      const object = await new USDLoader(manager).loadAsync(url, onProgress);
      return { object, animations: object.animations || [] };
    }
    case 'off': {
      const text = await new THREE.FileLoader(manager).loadAsync(url, onProgress);
      return { object: meshFromGeometry(parseOFF(text)), animations: [] };
    }
    case 'vrml': {
      const { VRMLLoader } = await import('three/addons/loaders/VRMLLoader.js');
      return { object: await new VRMLLoader(manager).loadAsync(url, onProgress), animations: [] };
    }
    case 'amf': {
      const { AMFLoader } = await import('three/addons/loaders/AMFLoader.js');
      return { object: await new AMFLoader(manager).loadAsync(url, onProgress), animations: [] };
    }
    case 'vtk': {
      const { VTKLoader } = await import('three/addons/loaders/VTKLoader.js');
      const geometry = await new VTKLoader(manager).loadAsync(url, onProgress);
      return { object: geometry.index || geometry.attributes.position.count % 3 === 0 ? meshFromGeometry(geometry) : pointsFromGeometry(geometry), animations: [] };
    }
    case 'pcd': {
      const { PCDLoader } = await import('three/addons/loaders/PCDLoader.js');
      return { object: await new PCDLoader(manager).loadAsync(url, onProgress), animations: [] };
    }
    case 'xyz': {
      const { XYZLoader } = await import('three/addons/loaders/XYZLoader.js');
      return { object: pointsFromGeometry(await new XYZLoader(manager).loadAsync(url, onProgress)), animations: [] };
    }
    case 'lwo': {
      const { LWOLoader } = await import('three/addons/loaders/LWOLoader.js');
      const { meshes } = await new LWOLoader(manager).loadAsync(url, onProgress);
      const group = new THREE.Group();
      meshes.forEach((m) => group.add(m));
      return { object: group, animations: [] };
    }
    case 'kmz': {
      const { KMZLoader } = await import('three/addons/loaders/KMZLoader.js');
      const kmz = await new KMZLoader(manager).loadAsync(url, onProgress);
      return { object: kmz.scene, animations: [] };
    }
  }
  throw Object.assign(new Error('unsupported'), { code: 'unsupported' });
}
