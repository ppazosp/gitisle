/**
 * The page's sea and the island's shore: sand, foam and shallows around the notch, as the
 * app's icon and share cards draw them. The notch itself is a page element (the black of the
 * hero, then the island); this canvas draws the water around wherever it is and whatever
 * size it has. The water drifts and the foam washes in and out on the sand.
 */

type Band = { reach: number; color: string; seed: number; drift: number; swash: number; lag: number };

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
  { reach: 47, color: '#ffffff', seed: 8.5, drift: 0, swash: 4.5, lag: 1.75 },
  { reach: 39, color: '#f5e5bd', seed: 8.5, drift: 0, swash: 0, lag: 0 },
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

  /** The notch grown by `reach`, its sides and bottom rippled along one continuous edge. */
  const band = (reach: number, corner: number, ripple: (d: number) => number, notch: DOMRect) => {
    const left = notch.left - reach;
    const right = notch.right + reach;
    const bottom = notch.bottom + reach;
    const top = -40;
    const radius = Math.max(0, Math.min(corner + reach, (right - left) / 2, bottom - top - 1));
    const side = bottom - radius - top;
    const arc = (Math.PI / 2) * radius;
    const straight = Math.max(0, right - left - 2 * radius);
    const length = side + arc + straight + arc + side;
    const step = 4;
    context.beginPath();
    for (let d = 0; d <= length; d += step) {
      let x: number;
      let y: number;
      let nx: number;
      let ny: number;
      let rest = d;
      if (rest < side) {
        [x, y, nx, ny] = [left, top + rest, -1, 0];
      } else if ((rest -= side) < arc) {
        const angle = Math.PI - rest / radius;
        [nx, ny] = [Math.cos(angle), Math.sin(angle)];
        [x, y] = [left + radius + nx * radius, bottom - radius + ny * radius];
      } else if ((rest -= arc) < straight) {
        [x, y, nx, ny] = [left + radius + rest, bottom, 0, 1];
      } else if ((rest -= straight) < arc) {
        const angle = Math.PI / 2 - rest / radius;
        [nx, ny] = [Math.cos(angle), Math.sin(angle)];
        [x, y] = [right - radius + nx * radius, bottom - radius + ny * radius];
      } else {
        rest -= arc;
        [x, y, nx, ny] = [right, bottom - radius - rest, 1, 0];
      }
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

  /**
   * The open sea isn't flat: rows of wave crests, broken into short runs, roll across it and
   * drift, lighter on top and a shade darker in the troughs behind them.
   */
  const swells = (time: number) => {
    const spacing = 58;
    context.lineCap = 'round';
    for (let row = -1; row <= height / spacing + 1; row++) {
      const base = row * spacing + (row % 2) * 14;
      const crest = (x: number) =>
        base +
        9 * Math.sin(x / 150 + row * 1.3 + time * 0.45) +
        4 * Math.sin(x / 61 - row * 0.7 + time * 0.8);
      // Crests come and go along the row, so the sea reads as waves, not stripes.
      const showing = (x: number) => Math.sin(x / 230 + row * 2.1 + time * 0.18) > 0.15;
      for (const [offset, color, line] of [
        [7, 'rgba(10, 40, 90, 0.16)', 6],
        [0, 'rgba(255, 255, 255, 0.11)', 2.5],
      ] as const) {
        context.strokeStyle = color;
        context.lineWidth = line;
        context.beginPath();
        let drawing = false;
        for (let x = -20; x <= width + 20; x += 8) {
          if (showing(x)) {
            if (drawing) context.lineTo(x, crest(x) + offset);
            else context.moveTo(x, crest(x) + offset);
            drawing = true;
          } else {
            drawing = false;
          }
        }
        context.stroke();
      }
    }
  };

  const draw = (time: number) => {
    if (!width || !height) return;
    context.clearRect(0, 0, width, height);
    context.fillStyle = SEA;
    context.fillRect(0, 0, width, height);
    swells(time);
    const notch = shape();
    if (!notch || notch.ring <= 0.01) return;
    const { rect, radius, ring } = notch;
    // Extra sand between the notch and the water, in points: the island grows, not the sea.
    const beach = notch.beach ?? 0;
    for (const b of BANDS) {
      // Swash: the band runs up the beach and back, a little after the one outside it.
      const wash = b.swash * ring * Math.sin(time * 0.9 - b.lag);
      const reach = b.reach * ring + wash + beach;
      const amplitude = (3 + b.reach * 0.04) * ring;
      // Waves keep their length on a small island too, so its shore doesn't crinkle.
      const along = (d: number) => d / Math.max(ring, 0.5);
      const shift = time * b.drift;
      band(
        reach,
        radius,
        (d) =>
          amplitude *
          (Math.sin(along(d) / 56 + b.seed + shift) +
            0.45 * Math.sin(along(d) / 23 + b.seed * 2.3 - shift * 1.3) +
            0.15 * Math.sin(along(d) / 11 + b.seed * 3.7 + shift * 0.6)),
        rect,
      );
      context.fillStyle = b.color;
      context.fill();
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
