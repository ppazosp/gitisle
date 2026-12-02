// The island for the social images: the sea, and the shore drawn around `.sand`, as the site's
// scripts/shore.ts draws it, frozen at one moment.
(() => {
  const BANDS = [
    [190, '#2973b3', 0], [150, '#338cc2', 1.7], [114, '#40a6cc', 3.4], [84, '#61c2d1', 5.1],
    [60, '#8fdbd6', 6.8], [47, '#ffffff', 8.5], [39, '#f5e5bd', 8.5], [22, '#ebd49e', 10.2],
  ];
  const canvas = document.querySelector('#shore');
  const sand = document.querySelector('.sand').getBoundingClientRect();
  const ring = Number(canvas.dataset.ring || 0.8);
  const corner = Number(canvas.dataset.radius || 48);
  const ratio = 2;
  const width = innerWidth;
  const height = innerHeight;
  canvas.width = width * ratio;
  canvas.height = height * ratio;
  const c = canvas.getContext('2d');
  c.scale(ratio, ratio);
  c.fillStyle = '#1f5c9e';
  c.fillRect(0, 0, width, height);
  for (const [reachAt, color, seed] of BANDS) {
    const reach = reachAt * ring;
    const amp = (3 + reachAt * 0.04) * ring;
    const left = sand.left - reach, right = sand.right + reach, bottom = sand.bottom + reach, top = -40;
    const radius = Math.min(corner + reach, (right - left) / 2);
    const side = bottom - radius - top, arc = (Math.PI / 2) * radius, straight = right - left - 2 * radius;
    const length = side + arc + straight + arc + side;
    c.beginPath();
    for (let d = 0; d <= length; d += 3) {
      let x, y, nx, ny, r = d;
      if (r < side) [x, y, nx, ny] = [left, top + r, -1, 0];
      else if ((r -= side) < arc) {
        const a = Math.PI - r / radius;
        [nx, ny] = [Math.cos(a), Math.sin(a)];
        [x, y] = [left + radius + nx * radius, bottom - radius + ny * radius];
      } else if ((r -= arc) < straight) [x, y, nx, ny] = [left + radius + r, bottom, 0, 1];
      else if ((r -= straight) < arc) {
        const a = Math.PI / 2 - r / radius;
        [nx, ny] = [Math.cos(a), Math.sin(a)];
        [x, y] = [right - radius + nx * radius, bottom - radius + ny * radius];
      } else {
        r -= arc;
        [x, y, nx, ny] = [right, bottom - radius - r, 1, 0];
      }
      const t = d / Math.max(ring, 0.5);
      const w = amp * (Math.sin(t / 56 + seed) + 0.45 * Math.sin(t / 23 + seed * 2.3) + 0.15 * Math.sin(t / 11 + seed * 3.7));
      d === 0 ? c.moveTo(x + nx * w, y + ny * w) : c.lineTo(x + nx * w, y + ny * w);
    }
    c.lineTo(right + 400, top);
    c.lineTo(left - 400, top);
    c.closePath();
    c.fillStyle = color;
    c.fill();
  }
})();
