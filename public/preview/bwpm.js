// BuildWright writes little-endian arrays and one atlas index per face.
export function readMesh(buffer, atlases) {
  const view = new DataView(buffer);
  if (
    buffer.byteLength < 28 ||
    view.getUint32(0) !== 0x4257504d ||
    view.getInt32(4, true) !== 1
  ) {
    throw new Error("Invalid BWPM v1 header");
  }
  const vertices = view.getInt32(8, true);
  const indexCount = view.getInt32(12, true);
  const textureCount = view.getInt32(16, true);
  const faces = view.getInt32(20, true);
  const stride = view.getInt32(24, true);
  const expectedSize =
    28 + vertices * 24 + indexCount * 4 + textureCount * 4 + faces;
  if (
    vertices < 1 ||
    faces < 1 ||
    ![3, 6].includes(stride) ||
    indexCount !== faces * stride ||
    textureCount < 1 ||
    textureCount !== atlases.length ||
    buffer.byteLength !== expectedSize
  ) {
    throw new Error("Invalid BWPM array sizes");
  }
  const xyz = new Float32Array(buffer, 28, vertices * 3);
  const uv = new Float32Array(
    buffer,
    xyz.byteOffset + xyz.byteLength,
    vertices * 2
  );
  const rgba = new Uint8Array(
    buffer,
    uv.byteOffset + uv.byteLength,
    vertices * 4
  );
  const indices = new Uint32Array(
    buffer,
    rgba.byteOffset + rgba.byteLength,
    indexCount
  );
  const ids = new Int32Array(
    buffer,
    indices.byteOffset + indices.byteLength,
    textureCount
  );
  const faceTextures = new Uint8Array(
    buffer,
    ids.byteOffset + ids.byteLength,
    faces
  );
  if (ids.some((id, i) => id !== atlases[i].textureId)) {
    throw new Error("Unexpected BWPM texture IDs");
  }
  const groups = atlases.map(() => ({ start: 0, count: 0 }));
  for (const texture of faceTextures) {
    if (texture >= groups.length) {
      throw new Error("Invalid BWPM atlas index");
    }
    groups[texture].count += stride;
  }
  let start = 0;
  for (const group of groups) {
    group.start = start;
    start += group.count;
  }
  const offsets = groups.map((group) => group.start);
  const sorted = new Uint32Array(indexCount);
  for (let face = 0; face < faces; face++) {
    const texture = faceTextures[face];
    sorted.set(
      indices.subarray(face * stride, (face + 1) * stride),
      offsets[texture]
    );
    offsets[texture] += stride;
  }
  return { xyz, uv, rgba, indices: sorted, groups };
}
