// One pixel per x/z column, shaded by the height of its top block. North is at the top.
export default function drawHeightMap(canvas, { dimensions, indices }) {
  const { x: width, y: height, z: depth } = dimensions;
  canvas.width = width;
  canvas.height = depth;
  const context = canvas.getContext("2d");
  if (!context) {
    return false;
  }
  const heights = new Uint8Array(width * depth);
  for (const index of indices) {
    const column = ((index >>> 10) & 1023) * width + (index & 1023);
    heights[column] = Math.max(heights[column], (index >>> 20) + 1);
  }
  for (let i = 0; i < heights.length; i++) {
    if (heights[i]) {
      const lightness = 26 + (heights[i] / height) * 46;
      context.fillStyle = `hsl(32 37% ${lightness}%)`;
      context.fillRect(i % width, Math.floor(i / width), 1, 1);
    }
  }
  return true;
}
