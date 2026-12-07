import * as THREE from "../vendor/three.module.min.js";
import { createSceneView, textureFromBlob } from "./viewer.js";

const sides = ["east", "west", "up", "down", "south", "north"];
const colors = {
  Wood: 0xae8053,
  Stone: 0x98938b,
  Ceramic: 0xb77858,
  Glass: 0xa2c8ce,
  Soil: 0x876846,
  Plant: 0x7d995e,
  Leaves: 0x71915c,
  Metal: 0xa7a8a6,
  Liquid: 0x6a9cbb,
  Snow: 0xe7eeed,
  Sand: 0xcfbc91,
  Brick: 0x9f715b,
};
const unit = new THREE.BoxGeometry(1, 1, 1).translate(0.5, 0.5, 0.5);

function transform(origin, angles, from, divisor) {
  const [x, y, z] = origin.map((n) => n / divisor);
  const rotation = new THREE.Euler(
    ...angles.map(THREE.MathUtils.degToRad),
    "XYZ"
  );
  return new THREE.Matrix4()
    .makeTranslation(x, y, z)
    .multiply(new THREE.Matrix4().makeRotationFromEuler(rotation))
    .multiply(
      new THREE.Matrix4().makeTranslation(
        from[0] / divisor - x,
        from[1] / divisor - y,
        from[2] / divisor - z
      )
    );
}

function shapeParts(shape, row) {
  const parts = [];
  let elements = 0;
  function visit(element, parent, depth) {
    if (++elements > 1024 || depth > 32) {
      throw new Error("Shape too complex");
    }
    const matrix = parent
      .clone()
      .multiply(
        transform(
          element.rotationOrigin || [0, 0, 0],
          [
            element.rotationX || 0,
            element.rotationY || 0,
            element.rotationZ || 0,
          ],
          element.from,
          16
        )
      );
    if (
      sides.some(
        (side) => element.faces?.[side] && element.faces[side].enabled !== false
      )
    ) {
      const size = element.to.map((n, i) => (n - element.from[i]) / 16);
      parts.push({
        matrix: matrix.clone().scale(new THREE.Vector3(...size)),
        faces: element.faces,
      });
    }
    for (const child of element.children || []) {
      visit(child, matrix, depth + 1);
    }
  }
  const root = transform(
    [0.5, 0.5, 0.5],
    row.rotation || [0, 0, 0],
    [0, 0, 0],
    1
  );
  for (const element of shape.elements) {
    visit(element, root, 0);
  }
  return parts;
}

async function blockShape(row, assets, cube, count) {
  if (!cube && row.shape && assets) {
    try {
      const file = await assets.find("shapes", row.shape);
      if (file && file.size <= 4 * 1024 * 1024) {
        const shape = JSON.parse((await file.text()).replace(/^\uFEFF/, ""));
        const parts = shapeParts(shape, row);
        if (parts.length && parts.length * count <= 150000) {
          return { parts, shape };
        }
      }
    } catch {
      // A missing permission or unreadable shape still has catalog selection boxes.
    }
  }
  const boxes = cube || !row.boxes?.length ? [[0, 0, 0, 1, 1, 1]] : row.boxes;
  return {
    parts: boxes.map(([x, y, z, ex, ey, ez]) => ({
      matrix: new THREE.Matrix4()
        .makeTranslation(x, y, z)
        .scale(new THREE.Vector3(ex - x, ey - y, ez - z)),
    })),
    shape: {},
  };
}

function instancesFor(data) {
  const batches = new Map();
  function add(id, instance, cube = false) {
    const key = id + (cube ? "-voxel" : "");
    if (!batches.has(key)) {
      batches.set(key, { row: data.palette[id], cube, instances: [] });
    }
    batches.get(key).instances.push(instance);
  }
  const carved = new Set();
  for (const carving of data.chisels) {
    const { x, y, z } = carving.position;
    carved.add((y << 20) | (z << 10) | x);
    for (const bits of carving.voxelCuboids) {
      const a = bits & 15,
        b = (bits >>> 4) & 15,
        c = (bits >>> 8) & 15;
      add(
        carving.blockIds[bits >>> 24],
        [
          x + a / 16,
          y + b / 16,
          z + c / 16,
          (((bits >>> 12) & 15) + 1 - a) / 16,
          (((bits >>> 16) & 15) + 1 - b) / 16,
          (((bits >>> 20) & 15) + 1 - c) / 16,
        ],
        true
      );
    }
  }
  data.indices.forEach((index, i) => {
    const id = data.blockIds[i];
    if (!carved.has(index) || data.palette[id].fluid) {
      add(id, [index & 1023, index >>> 20, (index >>> 10) & 1023, 1, 1, 1]);
    }
  });
  const thickness = 0.006;
  const overlays = [
    [0, 0, -thickness, 1, 1, thickness],
    [1, 0, 0, thickness, 1, 1],
    [0, 0, 1, 1, 1, thickness],
    [-thickness, 0, 0, thickness, 1, 1],
    [0, 1, 0, 1, thickness, 1],
    [0, -thickness, 0, 1, thickness, 1],
  ];
  data.decorIndices.forEach((index, i) => {
    const bits = data.decorIds[i];
    const [dx, dy, dz, sx, sy, sz] = overlays[bits >>> 24];
    add(
      bits & 0xffffff,
      [
        (index & 1023) + dx,
        (index >>> 20) + dy,
        ((index >>> 10) & 1023) + dz,
        sx,
        sy,
        sz,
      ],
      true
    );
  });
  return batches.values();
}

function faceTexture(row, shape, face, side) {
  const textures = row.textures || {};
  const alias = face?.texture?.replace(/^#/, "");
  const vertical = side === "up" || side === "down";
  const axis = side === "north" || side === "south" ? "northsouth" : "westeast";
  const key = [
    alias,
    side,
    "sides",
    vertical ? "verticals" : "horizontals",
    vertical ? null : axis,
    "all",
  ].find((k) => k && textures[k]);
  return {
    path:
      textures[key] || shape.textures?.[alias] || Object.values(textures)[0],
    rotation: (face?.rotation || 0) + (row.textureRotations?.[key] || 0),
    size: shape.textureSizes?.[alias] || [
      shape.textureWidth || 16,
      shape.textureHeight || 16,
    ],
  };
}

export async function createLocalPreview(canvas, data, assets, signal) {
  const group = new THREE.Group();
  const resources = new Set();
  const maps = new Map();
  const materials = new Map();
  const missing = new Set();
  const dispose = () => resources.forEach((r) => r.dispose());

  async function materialFor(row, path) {
    let map;
    if (assets && path) {
      if (!maps.has(path)) {
        let texture;
        try {
          const file = await assets.find("textures", path);
          texture = file && (await textureFromBlob(file, signal));
        } catch {
          signal.throwIfAborted();
        }
        if (texture) {
          resources.add(texture);
        } else {
          missing.add(path);
        }
        maps.set(path, texture || null);
      }
      map = maps.get(path);
    }
    const key = (map ? path : "") + "|" + row.material;
    if (!materials.has(key)) {
      const transparent = row.material === "Glass" || row.fluid;
      const material = new THREE.MeshLambertMaterial({
        map: map || null,
        color: map ? 0xffffff : colors[row.material] || 0xb5aa98,
        transparent: Boolean(transparent),
        opacity: transparent && !map ? 0.55 : 1,
        alphaTest: 0.15,
        side: THREE.DoubleSide,
      });
      materials.set(key, material);
      resources.add(material);
    }
    return materials.get(key);
  }

  try {
    for (const { row, cube, instances } of instancesFor(data)) {
      signal.throwIfAborted();
      const { parts, shape } = await blockShape(
        row,
        assets,
        cube,
        instances.length
      );
      signal.throwIfAborted();
      const buckets = new Map();
      for (const part of parts) {
        for (const [i, side] of sides.entries()) {
          const face = part.faces?.[side];
          if (part.faces && (!face || face.enabled === false)) {
            continue;
          }
          const { path, rotation, size } = faceTexture(row, shape, face, side);
          const material = await materialFor(row, path);
          if (!buckets.has(material)) {
            buckets.set(material, { positions: [], uvs: [] });
          }
          const bucket = buckets.get(material);
          const [u0, v0, u1, v1] = face?.uv || [0, 0, ...size];
          const uvOrder = [
            [u0, v0],
            [u1, v0],
            [u1, v1],
            [u0, v1],
          ];
          const shift = ((Math.round(rotation / 90) % 4) + 4) % 4;
          for (let j = 0; j < 6; j++) {
            const v = unit.index.getX(i * 6 + j);
            const point = new THREE.Vector3()
              .fromBufferAttribute(unit.attributes.position, v)
              .applyMatrix4(part.matrix);
            bucket.positions.push(point.x, point.y, point.z);
            const [u, w] = uvOrder[([0, 1, 3, 2][v % 4] + shift) % 4];
            bucket.uvs.push(u / size[0], 1 - w / size[1]);
          }
        }
      }
      for (const [material, { positions, uvs }] of buckets) {
        const geometry = new THREE.BufferGeometry();
        resources.add(geometry);
        geometry.setAttribute(
          "position",
          new THREE.Float32BufferAttribute(positions, 3)
        );
        geometry.setAttribute("uv", new THREE.Float32BufferAttribute(uvs, 2));
        geometry.computeVertexNormals();
        const mesh = new THREE.InstancedMesh(
          geometry,
          material,
          instances.length
        );
        resources.add(mesh);
        const matrix = new THREE.Matrix4();
        instances.forEach(([x, y, z, sx, sy, sz], i) => {
          mesh.setMatrixAt(
            i,
            matrix.makeScale(sx, sy, sz).setPosition(x, y, z)
          );
        });
        group.add(mesh);
      }
    }
    signal.throwIfAborted();
    return {
      ...createSceneView(canvas, group, dispose),
      missingTextures: missing.size,
    };
  } catch (error) {
    dispose();
    throw error;
  }
}
