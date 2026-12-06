import * as THREE from "../vendor/three.module.min.js";
import { readMesh } from "./bwpm.js";

let renderer;
function sharedRenderer() {
  if (!renderer) {
    renderer = new THREE.WebGLRenderer({
      alpha: true,
      antialias: true,
      powerPreference: "low-power",
    });
    renderer.setClearColor(0x000000, 0);
  }
  return renderer;
}

async function fetchFile(url, signal) {
  const response = await fetch(url, { signal, credentials: "same-origin" });
  if (!response.ok) {
    throw new Error("Preview asset returned HTTP " + response.status);
  }
  return response;
}

export async function textureFromBlob(blob, signal) {
  const image = new Image();
  const objectUrl = URL.createObjectURL(blob);
  try {
    image.src = objectUrl;
    await image.decode();
    signal.throwIfAborted();
    const texture = new THREE.Texture(image);
    texture.colorSpace = THREE.SRGBColorSpace;
    texture.magFilter = THREE.NearestFilter;
    texture.minFilter = THREE.NearestMipmapNearestFilter;
    // The exported PNG stores UV row zero at the bottom.
    texture.flipY = true;
    texture.needsUpdate = true;
    return texture;
  } finally {
    URL.revokeObjectURL(objectUrl);
  }
}

export async function createPreview(canvas, baseUrl, manifest, signal) {
  signal.throwIfAborted();
  const bytes = await (
    await fetchFile(baseUrl + "preview.mesh", signal)
  ).arrayBuffer();
  const data = readMesh(bytes, manifest.atlases);
  const geometry = new THREE.BufferGeometry();
  const materials = [];
  function dispose() {
    geometry.dispose();
    for (const material of materials) {
      material.map.dispose();
      material.dispose();
    }
  }

  try {
    geometry.setAttribute("position", new THREE.BufferAttribute(data.xyz, 3));
    geometry.setAttribute("uv", new THREE.BufferAttribute(data.uv, 2));
    geometry.setAttribute(
      "color",
      new THREE.BufferAttribute(data.rgba, 4, true)
    );
    geometry.setIndex(new THREE.BufferAttribute(data.indices, 1));
    data.groups.forEach(({ start, count }, index) =>
      geometry.addGroup(start, count, index)
    );
    geometry.computeVertexNormals();
    geometry.computeBoundingBox();
    for (const atlas of manifest.atlases) {
      const response = await fetchFile(
        baseUrl + encodeURIComponent(atlas.file),
        signal
      );
      const map = await textureFromBlob(await response.blob(), signal);
      materials.push(
        new THREE.MeshLambertMaterial({
          map,
          vertexColors: true,
          side: THREE.DoubleSide,
          transparent: true,
          alphaTest: 0.005,
        })
      );
    }
    signal.throwIfAborted();
    return createSceneView(
      canvas,
      new THREE.Mesh(geometry, materials),
      dispose
    );
  } catch (error) {
    dispose();
    throw error;
  }
}

export function createSceneView(canvas, model, release) {
  const gl = sharedRenderer();
  const context = canvas.getContext("2d");
  const scene = new THREE.Scene();
  const mesh = new THREE.Group();
  mesh.add(model);
  const bounds = new THREE.Box3().setFromObject(model);
  bounds.getCenter(mesh.position).negate();
  scene.add(mesh, new THREE.HemisphereLight(0xfffaf0, 0xd3dfed, 2.0));
  const sunlight = new THREE.DirectionalLight(0xfff5e5, 1.65);
  sunlight.position.set(-4, 8, 5);
  scene.add(sunlight);

  const size = bounds.getSize(new THREE.Vector3());
  const radius = Math.max(size.length() / 2, 0.01);
  const camera = new THREE.OrthographicCamera(
    -1,
    1,
    1,
    -1,
    radius * 0.01,
    radius * 8
  );
  const initialYaw = Math.PI / 4;
  const initialPitch = Math.PI / 7;
  let yaw = initialYaw,
    pitch = initialPitch,
    zoom = 1;
  function draw() {
    const scale = Math.min(window.devicePixelRatio || 1, 2);
    const width = Math.max(1, Math.round(canvas.clientWidth * scale));
    const height = Math.max(1, Math.round(canvas.clientHeight * scale));
    const aspect = width / height;
    const diagonal = (size.x + size.z) * Math.SQRT1_2;
    const span = Math.max(
      diagonal / aspect,
      diagonal * Math.sin(initialPitch) + size.y * Math.cos(initialPitch),
      0.01
    );
    const half = (span * 0.58) / zoom;
    Object.assign(camera, {
      left: -half * aspect,
      right: half * aspect,
      top: half,
      bottom: -half,
    });
    camera.position
      .set(
        Math.sin(yaw) * Math.cos(pitch),
        Math.sin(pitch),
        Math.cos(yaw) * Math.cos(pitch)
      )
      .multiplyScalar(radius * 3);
    camera.lookAt(0, 0, 0);
    camera.updateProjectionMatrix();
    if (gl.domElement.width !== width || gl.domElement.height !== height) {
      gl.setSize(width, height, false);
    }
    gl.render(scene, camera);
    if (canvas.width !== width || canvas.height !== height) {
      canvas.width = width;
      canvas.height = height;
    } else {
      context.clearRect(0, 0, width, height);
    }
    context.drawImage(gl.domElement, 0, 0);
  }
  draw();
  return {
    draw,
    dispose() {
      release();
      gl.renderLists.dispose();
    },
    rotate(dx, dy) {
      yaw += dx;
      pitch = THREE.MathUtils.clamp(pitch + dy, -1.5, 1.5);
      draw();
    },
    zoomBy(factor) {
      zoom = THREE.MathUtils.clamp(zoom * factor, 0.25, 6);
      draw();
    },
    reset() {
      yaw = initialYaw;
      pitch = initialPitch;
      zoom = 1;
      draw();
    },
  };
}
