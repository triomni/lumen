import * as THREE from 'three';
import { EffectComposer } from 'three/addons/postprocessing/EffectComposer.js';
import { RenderPass } from 'three/addons/postprocessing/RenderPass.js';
import { Pass } from 'three/addons/postprocessing/Pass.js';
import { GTAOPass } from 'three/addons/postprocessing/GTAOPass.js';
import { UnrealBloomPass } from 'three/addons/postprocessing/UnrealBloomPass.js';
import { OutputPass } from 'three/addons/postprocessing/OutputPass.js';
import { ShaderPass } from 'three/addons/postprocessing/ShaderPass.js';

// Post-processing is only loaded and used while at least one effect is switched on;
// otherwise the viewer renders straight to the canvas.

const GradeShader = {
  uniforms: {
    tDiffuse: { value: null },
    vignette: { value: 0 },
    contrast: { value: 0 },
    saturation: { value: 0 },
  },
  vertexShader: /* glsl */ `
    varying vec2 vUv;
    void main() { vUv = uv; gl_Position = projectionMatrix * modelViewMatrix * vec4(position, 1.0); }`,
  fragmentShader: /* glsl */ `
    uniform sampler2D tDiffuse;
    uniform float vignette, contrast, saturation;
    varying vec2 vUv;
    void main() {
      vec4 c = texture2D(tDiffuse, vUv);
      vec3 col = c.rgb;
      float l = dot(col, vec3(0.2126, 0.7152, 0.0722));
      col = mix(vec3(l), col, 1.0 + saturation);
      col = (col - 0.5) * (1.0 + contrast) + 0.5;
      float d = length((vUv - 0.5) * vec2(1.0, 0.85)) * 1.45;
      col *= mix(1.0, smoothstep(1.0, 0.25, d), vignette);
      gl_FragColor = vec4(clamp(col, 0.0, 1.0), c.a);
    }`,
};

/** Runs a callback that draws into the current read buffer (used for the wireframe overlay). */
class CallbackPass extends Pass {
  constructor(fn) {
    super();
    this.fn = fn;
    this.needsSwap = false;
  }
  render(renderer, writeBuffer, readBuffer) {
    renderer.setRenderTarget(readBuffer);
    this.fn();
  }
}

export class PostFX {
  constructor(renderer, scene, camera, overlay) {
    const size = renderer.getSize(new THREE.Vector2());
    const pr = renderer.getPixelRatio();
    const target = new THREE.WebGLRenderTarget(size.x * pr, size.y * pr, {
      type: THREE.HalfFloatType,
      samples: 4,
    });
    this.composer = new EffectComposer(renderer, target);
    this.composer.setPixelRatio(pr);
    this.composer.setSize(size.x, size.y);

    this.renderPass = new RenderPass(scene, camera);
    this.overlayPass = new CallbackPass(overlay);
    // Ambient occlusion is soft by nature, so it runs at half resolution (a quarter of the pixels).
    this.gtao = new GTAOPass(scene, camera, (size.x * pr) / 2, (size.y * pr) / 2);
    this.gtao.updateGtaoMaterial({ radius: 0.3, distanceExponent: 1.5, thickness: 1, scale: 1, samples: 12 });
    this.gtao.updatePdMaterial({ lumaPhi: 10, depthPhi: 2, normalPhi: 3, radius: 4, rings: 2, samples: 8 });
    this.bloom = new UnrealBloomPass(new THREE.Vector2(size.x, size.y), 0.5, 0.45, 0.85);
    this.output = new OutputPass();
    this.grade = new ShaderPass(GradeShader);

    for (const p of [this.renderPass, this.overlayPass, this.gtao, this.bloom, this.output, this.grade]) {
      this.composer.addPass(p);
    }
    // addPass() resizes every pass to full resolution; put the AO pass back to half.
    this.gtao.setSize((size.x * pr) / 2, (size.y * pr) / 2);
  }

  update(s, overlay) {
    this.overlayPass.enabled = overlay;
    this.gtao.enabled = s.ssao > 0;
    this.gtao.blendIntensity = s.ssao;
    this.bloom.enabled = s.bloom > 0;
    this.bloom.strength = s.bloom * 1.5;
    const grade = s.vignette > 0 || s.contrast !== 0 || s.saturation !== 0;
    this.grade.enabled = grade;
    const u = this.grade.uniforms;
    u.vignette.value = s.vignette;
    u.contrast.value = s.contrast;
    u.saturation.value = s.saturation;
  }

  setSize(width, height, pixelRatio) {
    this.composer.setPixelRatio(pixelRatio);
    this.composer.setSize(width, height);
    this.gtao.setSize((width * pixelRatio) / 2, (height * pixelRatio) / 2);
  }

  render() {
    this.composer.render();
  }

  dispose() {
    this.composer.passes.forEach((p) => p.dispose?.());
    this.composer.dispose();
  }
}
