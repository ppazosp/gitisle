/**
 * The hero's island: GitIsle's notch as a black island, ringed by sand, foam and sea, as the
 * app's icon and share cards draw it. The water drifts and the foam washes in and out on the
 * sand. Drawn on a canvas that's clear inside the notch, so the hero's content shows there.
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
const SEA = '#1f5c9e';
/** The card's sea below the notch: the scale the bands are tuned for. */
const CARD_SHORE = 142;
/** The notch's corner radius at the card's scale. */
const CARD_RADIUS = 58;

export type ShoreLayout = { side: number; bottom: number };

export function startShore(canvas: HTMLCanvasElement, layout: () => ShoreLayout, animate: boolean) {
  const context = canvas.getContext('2d');
  if (!context) return () => {};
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
  const band = (reach: number, ripple: (d: number) => number, scale: number, notch: DOMRect) => {
    const radius = CARD_RADIUS * scale + reach;
    const left = notch.left - reach;
    const right = notch.right + reach;
    const bottom = notch.bottom + reach;
    const top = -40;
    const side = bottom - radius - top;
    const arc = (Math.PI / 2) * radius;
    const straight = right - left - 2 * radius;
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

  const draw = (time: number) => {
    if (!width || !height) return;
    const { side, bottom } = layout();
    const scale = bottom / CARD_SHORE;
    const notch = new DOMRect(side, 0, width - side * 2, height - bottom);
    context.clearRect(0, 0, width, height);
    context.fillStyle = SEA;
    context.fillRect(0, 0, width, height);
    for (const b of BANDS) {
      // Swash: the band runs up the beach and back, a little after the one outside it.
      const wash = b.swash * scale * Math.sin(time * 0.9 - b.lag);
      const reach = b.reach * scale + wash;
      const amplitude = (3 + b.reach * 0.04) * scale;
      const along = (d: number) => d / scale;
      const shift = time * b.drift;
      band(
        reach,
        (d) =>
          amplitude *
          (Math.sin(along(d) / 56 + b.seed + shift) +
            0.45 * Math.sin(along(d) / 23 + b.seed * 2.3 - shift * 1.3) +
            0.15 * Math.sin(along(d) / 11 + b.seed * 3.7 + shift * 0.6)),
        scale,
        notch,
      );
      context.fillStyle = b.color;
      context.fill();
    }
    // The notch itself is clear, so the hero's own black and content show through.
    const radius = CARD_RADIUS * scale;
    context.globalCompositeOperation = 'destination-out';
    context.beginPath();
    context.moveTo(notch.left, -1);
    context.lineTo(notch.right, -1);
    context.lineTo(notch.right, notch.bottom - radius);
    context.arcTo(notch.right, notch.bottom, notch.right - radius, notch.bottom, radius);
    context.lineTo(notch.left + radius, notch.bottom);
    context.arcTo(notch.left, notch.bottom, notch.left, notch.bottom - radius, radius);
    context.closePath();
    context.fill();
    context.globalCompositeOperation = 'source-over';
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

  // Only while it's on screen and the tab is in front: no work for a hero scrolled away.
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

  return () => {
    stop();
    observer.disconnect();
    sizeObserver.disconnect();
    document.removeEventListener('visibilitychange', onVisibility);
  };
}
