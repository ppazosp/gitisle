/**
 * The page's sea and the island's shore: sand, foam and shallows around the notch, as the
 * app's icon and share cards draw them. The notch itself is a page element (the black of the
 * hero, then the island); this canvas draws the water around wherever it is and whatever
 * size it has. The water drifts and the foam washes in and out on the sand.
 */

type Band = {
  reach: number;
  color: string;
  seed: number;
  drift: number;
  swash: number;
  lag: number;
  /** The foam: it has the wet sand's edge, and washes up until it meets it exactly. */
  meets?: number;
};

// From the outside in, as in the app's share cards (IslandShore in StackShareCard.swift):
// how far each band reaches past the notch at the card's scale, its colour and its waves.
// `drift` moves the waves along the shore, `swash` is how far the band washes in and out,
// and `lag` delays it after the band outside it, so the water rolls in towards the sand.
const BANDS: Band[] = [
  { reach: 190, color: '#2973b3', seed: 0, drift: 0.11, swash: 5, lag: 0 },
  { reach: 150, color: '#338cc2', seed: 1.7, drift: 0.14, swash: 6, lag: 0.35 },
  { reach: 114, color: '#40a6cc', seed: 3.4, drift: 0.17, swash: 7, lag: 0.7 },
  { reach: 84, color: '#61c2d1', seed: 5.1, drift: 0.2, swash: 8, lag: 1.05 },
  { reach: 60, color: '#8fdbd6', seed: 6.8, drift: 0.23, swash: 7, lag: 1.4 },
  { reach: 47, color: '#ffffff', seed: 8.5, drift: 0.12, swash: 11, lag: 1.75, meets: 39 },
  { reach: 39, color: '#f5e5bd', seed: 8.5, drift: 0.12, swash: 2.5, lag: 1.75 },
  { reach: 22, color: '#ebd49e', seed: 10.2, drift: 0, swash: 0, lag: 0 },
];
export const SEA = '#1f5c9e';

/**
 * Where the notch is now, in window points: its box, the radius of its lower corners, and
 * `ring`, how wide its shore is against the share card's (1 as wide; 0 none, under the tide).
 */
export type NotchShape = { rect: DOMRect; radius: number; ring: number; beach?: number };

export type Shore = { redraw: () => void; stop: () => void };

export function startShore(
  canvas: HTMLCanvasElement,
  shape: () => NotchShape | null,
  animate: boolean,
): Shore {
  const context = canvas.getContext('2d');
  if (!context) return { redraw: () => {}, stop: () => {} };
  let width = 0;
  let height = 0;
  let frame = 0;
  let visible = true;

  const resize = () => {
    const ratio = Math.min(window.devicePixelRatio || 1, 2);
    width = canvas.clientWidth;
    height = canvas.clientHeight;
    canvas.width = Math.round(width * ratio);
    canvas.height = Math.round(height * ratio);
    context.setTransform(ratio, 0, 0, ratio, 0, 0);
    draw(performance.now() / 1000);
  };

  /**
   * The notch's outline grown by `reach`: down its left side, round its lower corners and
   * along its bottom, then up its right side. `at(d)` is the point `d` along it, with the
   * outward normal there; both ends are above the window.
   */
  const outline = (reach: number, corner: number, notch: DOMRect) => {
    const left = notch.left - reach;
    const right = notch.right + reach;
    const bottom = notch.bottom + reach;
    const top = -40;
    const radius = Math.max(0, Math.min(corner + reach, (right - left) / 2, bottom - top - 1));
    const side = bottom - radius - top;
    const arc = (Math.PI / 2) * radius;
    const straight = Math.max(0, right - left - 2 * radius);
    const length = side + arc + straight + arc + side;
    const at = (d: number): [number, number, number, number] => {
      let rest = d;
      if (rest < side) return [left, top + rest, -1, 0];
      if ((rest -= side) < arc) {
        const angle = Math.PI - rest / radius;
        const [nx, ny] = [Math.cos(angle), Math.sin(angle)];
        return [left + radius + nx * radius, bottom - radius + ny * radius, nx, ny];
      }
      if ((rest -= arc) < straight) return [left + radius + rest, bottom, 0, 1];
      if ((rest -= straight) < arc) {
        const angle = Math.PI / 2 - rest / radius;
        const [nx, ny] = [Math.cos(angle), Math.sin(angle)];
        return [right - radius + nx * radius, bottom - radius + ny * radius, nx, ny];
      }
      rest -= arc;
      return [right, bottom - radius - rest, 1, 0];
    };
    return { left, right, top, length, at };
  };

  /** The notch grown by `reach`, its sides and bottom rippled along one continuous edge. */
  const band = (reach: number, corner: number, ripple: (d: number) => number, notch: DOMRect) => {
    const { left, right, top, length, at } = outline(reach, corner, notch);
    const step = 4;
    context.beginPath();
    for (let d = 0; d <= length; d += step) {
      const [x, y, nx, ny] = at(d);
      const wobble = ripple(d);
      const px = x + nx * wobble;
      const py = y + ny * wobble;
      if (d === 0) context.moveTo(px, py);
      else context.lineTo(px, py);
    }
    // Close along the top edge, above the canvas.
    context.lineTo(right + 400, top);
    context.lineTo(left - 400, top);
    context.closePath();
  };

  /** A crab seen from above at (x, y), its claws towards `angle`'s land side, legs at `step`. */
  const crab = (x: number, y: number, angle: number, size: number, step: number) => {
    context.save();
    context.translate(x, y);
    context.rotate(angle);
    context.scale(size, size);
    context.lineCap = 'round';
    // Shadow on the sand.
    context.fillStyle = 'rgba(120, 85, 35, 0.22)';
    context.beginPath();
    context.ellipse(1.2, 1.6, 8, 5.6, 0, 0, Math.PI * 2);
    context.fill();
    // Legs, three a side, the sides stepping in turn.
    context.strokeStyle = '#b8442a';
    context.lineWidth = 1.3;
    for (const side of [-1, 1]) {
      for (let i = 0; i < 3; i++) {
        const swing = Math.sin(step + i * 2.1 + (side > 0 ? Math.PI : 0)) * 1.6;
        const y0 = -1 + i * 2.2;
        context.beginPath();
        context.moveTo(side * 5.5, y0);
        context.lineTo(side * 9, y0 + 1 + swing);
        context.lineTo(side * 11, y0 + 3.5 + swing);
        context.stroke();
      }
    }
    // Claws, forward, towards the land.
    context.lineWidth = 1.6;
    for (const side of [-1, 1]) {
      context.beginPath();
      context.moveTo(side * 4, -3);
      context.lineTo(side * 6, -7.5);
      context.stroke();
      context.fillStyle = '#d95a3a';
      context.beginPath();
      context.ellipse(side * 6.3, -9, 2.4, 2, side * 0.4, 0, Math.PI * 2);
      context.fill();
    }
    // Shell.
    context.fillStyle = '#e0653f';
    context.beginPath();
    context.ellipse(0, 0, 7, 5, 0, 0, Math.PI * 2);
    context.fill();
    context.fillStyle = 'rgba(255, 220, 190, 0.35)';
    context.beginPath();
    context.ellipse(-1.5, -1.5, 3.5, 2, -0.3, 0, Math.PI * 2);
    context.fill();
    // Eyes on stalks.
    context.fillStyle = '#2a1a12';
    for (const side of [-1, 1]) {
      context.beginPath();
      context.arc(side * 2, -5.4, 1.1, 0, Math.PI * 2);
      context.fill();
    }
    context.restore();
  };

  // Crabs on the wet sand, each walking sideways for a while, then stopping. They run
  // from the pointer. Positions are fractions of the shore, so they survive resizes.
  type Crab = { at: number; dir: number; speed: number; walk: number; step: number; fear: number };
  // Three of them, somewhere new on every visit: one in each third of the shore.
  const crabs: Crab[] = [0, 1, 2].map((i) => ({
    at: (i + 0.15 + Math.random() * 0.7) / 3,
    dir: i % 2 ? 1 : -1,
    speed: 0,
    walk: (i * 1.7) % 3,
    step: i,
    fear: 0,
  }));
  let pointer: [number, number] | null = null;
  window.addEventListener('pointermove', (e) => (pointer = [e.clientX, e.clientY]), { passive: true });
  document.addEventListener('pointerleave', () => (pointer = null));
  let last = 0;

  const moveCrabs = (
    time: number,
    length: number,
    at: (d: number) => number[],
    scale: number,
    notch: DOMRect,
  ) => {
    const dt = last ? Math.min(0.1, time - last) : 0;
    last = time;
    if (!animate) return;
    for (const c of crabs) {
      const [x, y] = at(c.at * length);
      // Run from the pointer when it comes close on the beach or the water, away from it
      // along the shore; not while it's over the page's own sand, using its buttons.
      const onPage =
        pointer &&
        pointer[0] > notch.left &&
        pointer[0] < notch.right &&
        pointer[1] < notch.bottom;
      if (pointer && !onPage && Math.hypot(pointer[0] - x, pointer[1] - y) < 60 * scale) {
        const [bx, by] = at(((c.at + 0.01) % 1) * length);
        const near = Math.hypot(pointer[0] - x, pointer[1] - y);
        c.dir = Math.hypot(pointer[0] - bx, pointer[1] - by) > near ? 1 : -1;
        c.fear = 0.9;
        c.walk = 0.8;
      }
      c.walk -= dt;
      if (c.walk <= 0) {
        // Walk for a while, or stop for a while; sometimes turn round.
        const walking = c.speed === 0;
        c.speed = walking ? 7 + Math.random() * 7 : 0;
        c.walk = walking ? 1.2 + Math.random() * 2.5 : 0.8 + Math.random() * 2.5;
        if (walking && Math.random() < 0.4) c.dir = -c.dir;
      }
      c.fear = Math.max(0, c.fear - dt);
      const speed = c.fear > 0 ? 40 : c.speed;
      if (speed > 0) {
        c.at = (((c.at + (c.dir * speed * scale * dt) / length) % 1) + 1) % 1;
        c.step += dt * speed * 0.9;
      }
    }
  };

  const draw = (time: number) => {
    if (!width || !height) return;
    context.clearRect(0, 0, width, height);
    context.fillStyle = SEA;
    context.fillRect(0, 0, width, height);
    const notch = shape();
    if (!notch || notch.ring <= 0.01) return;
    const { rect, radius, ring } = notch;
    // Extra sand between the notch and the water, in points: the island grows, not the sea.
    const beach = notch.beach ?? 0;
    // Where a band's edge is now: how far it reaches past the notch, and its waves.
    const edge = (b: Band) => {
      // Swash: the band runs up the beach and back, a little after the one outside it.
      const wash = b.swash * ring * Math.sin(time * 0.9 - b.lag);
      const reach = b.reach * ring + wash + beach;
      const amplitude = (3 + b.reach * 0.04) * ring;
      // Waves keep their length on a small island too, so its shore doesn't crinkle.
      const along = (d: number) => d / Math.max(ring, 0.5);
      const shift = time * b.drift;
      const ripple = (d: number) =>
        amplitude *
        (Math.sin(along(d) / 56 + b.seed + shift) +
          0.45 * Math.sin(along(d) / 23 + b.seed * 2.3 - shift * 1.3) +
          0.15 * Math.sin(along(d) / 11 + b.seed * 3.7 + shift * 0.6));
      return { reach, ripple };
    };
    for (const b of BANDS) {
      let { reach, ripple } = edge(b);
      const sand = b.meets !== undefined ? BANDS.find((o) => o.reach === b.meets) : undefined;
      if (sand) {
        // The foam takes the sand's edge and runs up the beach until the two meet, then
        // draws back: the gap between them opens and closes with the swash.
        const wet = edge(sand);
        const tide = (1 + Math.sin(time * 0.9 - b.lag)) / 2;
        reach = wet.reach + b.swash * ring * tide;
        ripple = wet.ripple;
      }
      band(reach, radius, ripple, rect);
      context.fillStyle = b.color;
      context.fill();
    }
    // The crabs, on the wet sand inside the foam.
    const scale = 1.3 * Math.min(1.15, Math.max(0.75, ring));
    const shore = outline(26 * ring + beach, radius, rect);
    moveCrabs(time, shore.length, shore.at, scale, rect);
    for (const c of crabs) {
      const [x, y, nx, ny] = shore.at(c.at * shore.length);
      if (y < -20 || y > height + 20) continue;
      crab(x, y, Math.atan2(-nx, ny), scale, c.step);
    }
  };

  const loop = (now: number) => {
    draw(now / 1000);
    frame = requestAnimationFrame(loop);
  };
  const play = () => {
    if (animate && visible && !document.hidden && !frame) frame = requestAnimationFrame(loop);
  };
  const stop = () => {
    cancelAnimationFrame(frame);
    frame = 0;
  };

  // Only while the tab is in front: no work for a page nobody's looking at.
  const observer = new IntersectionObserver(([entry]) => {
    visible = entry.isIntersecting;
    if (visible) play();
    else stop();
  });
  observer.observe(canvas);
  const onVisibility = () => (document.hidden ? stop() : play());
  document.addEventListener('visibilitychange', onVisibility);
  const sizeObserver = new ResizeObserver(resize);
  sizeObserver.observe(canvas);
  resize();
  play();

  return {
    // Still water redraws when the notch moves; moving water picks it up on its next frame.
    redraw: () => {
      if (!frame) draw(performance.now() / 1000);
    },
    stop: () => {
      stop();
      observer.disconnect();
      sizeObserver.disconnect();
      document.removeEventListener('visibilitychange', onVisibility);
    },
  };
}
