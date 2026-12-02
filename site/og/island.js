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
  // The notch's outline grown by `reach`, as shore.ts walks it: down the left side, round
  // the corners and along the bottom, up the right side.
  const outline = (reach) => {
    const left = sand.left - reach, right = sand.right + reach, bottom = sand.bottom + reach, top = -40;
    const radius = Math.min(corner + reach, (right - left) / 2);
    const side = bottom - radius - top, arc = (Math.PI / 2) * radius, straight = right - left - 2 * radius;
    const length = side + arc + straight + arc + side;
    const at = (d) => {
      let r = d;
      if (r < side) return [left, top + r, -1, 0];
      if ((r -= side) < arc) {
        const a = Math.PI - r / radius;
        return [left + radius + Math.cos(a) * radius, bottom - radius + Math.sin(a) * radius, Math.cos(a), Math.sin(a)];
      }
      if ((r -= arc) < straight) return [left + radius + r, bottom, 0, 1];
      if ((r -= straight) < arc) {
        const a = Math.PI / 2 - r / radius;
        return [right - radius + Math.cos(a) * radius, bottom - radius + Math.sin(a) * radius, Math.cos(a), Math.sin(a)];
      }
      r -= arc;
      return [right, bottom - radius - r, 1, 0];
    };
    return { left, right, top, length, at };
  };
  for (const [reachAt, color, seed] of BANDS) {
    const amp = (3 + reachAt * 0.04) * ring;
    const { left, right, top, length, at } = outline(reachAt * ring);
    c.beginPath();
    for (let d = 0; d <= length; d += 3) {
      const [x, y, nx, ny] = at(d);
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

  // The site's crabs, mid-step on the wet sand. `data-crabs` places them along the shore.
  const crab = (x, y, angle, size, step) => {
    c.save();
    c.translate(x, y);
    c.rotate(angle);
    c.scale(size, size);
    c.lineCap = 'round';
    c.fillStyle = 'rgba(120, 85, 35, 0.22)';
    c.beginPath();
    c.ellipse(1.2, 1.6, 8, 5.6, 0, 0, Math.PI * 2);
    c.fill();
    c.strokeStyle = '#b8442a';
    c.lineWidth = 1.3;
    for (const s of [-1, 1]) {
      for (let i = 0; i < 3; i++) {
        const swing = Math.sin(step + i * 2.1 + (s > 0 ? Math.PI : 0)) * 1.6;
        const y0 = -1 + i * 2.2;
        c.beginPath();
        c.moveTo(s * 5.5, y0);
        c.lineTo(s * 9, y0 + 1 + swing);
        c.lineTo(s * 11, y0 + 3.5 + swing);
        c.stroke();
      }
    }
    c.lineWidth = 1.6;
    for (const s of [-1, 1]) {
      c.beginPath();
      c.moveTo(s * 4, -3);
      c.lineTo(s * 6, -7.5);
      c.stroke();
      c.fillStyle = '#d95a3a';
      c.beginPath();
      c.ellipse(s * 6.3, -9, 2.4, 2, s * 0.4, 0, Math.PI * 2);
      c.fill();
    }
    c.fillStyle = '#e0653f';
    c.beginPath();
    c.ellipse(0, 0, 7, 5, 0, 0, Math.PI * 2);
    c.fill();
    c.fillStyle = 'rgba(255, 220, 190, 0.35)';
    c.beginPath();
    c.ellipse(-1.5, -1.5, 3.5, 2, -0.3, 0, Math.PI * 2);
    c.fill();
    c.fillStyle = '#2a1a12';
    for (const s of [-1, 1]) {
      c.beginPath();
      c.arc(s * 2, -5.4, 1.1, 0, Math.PI * 2);
      c.fill();
    }
    c.restore();
  };
  const shore = outline(26 * ring);
  const size = Number(canvas.dataset.crabSize || 1.4);
  // Each crab a little turned and mid-step in its own way, so they don't line up.
  const turn = [0.35, -0.25, 0.15];
  (canvas.dataset.crabs || '').split(' ').filter(Boolean).forEach((f, i) => {
    const [x, y, nx, ny] = shore.at(Number(f) * shore.length);
    crab(x, y, Math.atan2(-nx, ny) + turn[i % 3], size, 0.7 + i * 2.6);
  });
})();
