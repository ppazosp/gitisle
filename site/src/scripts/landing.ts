import { gsap } from 'gsap';
import { SplitText } from 'gsap/SplitText';
import { startShore } from './shore';

gsap.registerPlugin(SplitText);

const root = document.documentElement;
const still = window.matchMedia('(prefers-reduced-motion: reduce)').matches;

/* ---------- The island: the notch and the shore around it ---------- */

const notch = document.querySelector<HTMLElement>('[data-notch]');
const shoreCanvas = document.querySelector<HTMLCanvasElement>('[data-shore]');

/** How wide the shore is against the share card's, from the sea left under the notch. */
let ring = 1;

// The notch takes most of the window, leaving the beach and the shore around it in view.
const layout = () => {
  const wide = window.innerWidth >= 900;
  const side = wide ? Math.max(40, window.innerWidth * 0.08) : 14;
  const height = wide ? Math.round(window.innerHeight * 0.72) : 0;
  const below = wide ? window.innerHeight - height : 150;
  ring = Math.min(1.4, Math.max(0.55, below / 200));
  root.style.setProperty('--side', `${Math.round(side)}px`);
  root.style.setProperty('--notch-h', wide ? `${height}px` : 'auto');
  root.style.setProperty('--radius', `${Math.round(58 * ring)}px`);
};
layout();
window.addEventListener('resize', layout);

if (notch && shoreCanvas) {
  startShore(
    shoreCanvas,
    () => ({ rect: notch.getBoundingClientRect(), radius: 58 * ring, ring }),
    !still,
  );
}

/* ---------- Intro ---------- */

if (!still) {
  SplitText.create('#hero-title', {
    type: 'words,lines',
    mask: 'lines',
    autoSplit: true,
    onSplit: (self) => {
      gsap.set(self.masks, { paddingBottom: '0.12em', marginBottom: '-0.12em' });
      gsap.set('#hero-title', { visibility: 'visible' });
      return gsap.from(self.words, { yPercent: 115, duration: 1.1, ease: 'expo.out', stagger: 0.06, delay: 0.1 });
    },
  });
  gsap.fromTo(
    '[data-intro]',
    { y: 22, autoAlpha: 0 },
    {
      y: 0,
      autoAlpha: 1,
      duration: 0.9,
      ease: 'power3.out',
      stagger: 0.08,
      delay: 0.4,
      onComplete: () => root.classList.add('intro-done'),
    },
  );
} else {
  root.classList.add('intro-done');
}

/* ---------- The app, on a loop ---------- */

type Size = { w: number; h: number };
/** One shape of the island; captures in a row with the same caption play under it. */
type State = { id: string; w: number; h: number; r: number; caption?: string; hold: number };

const demo = document.querySelector<HTMLElement>('[data-demo]');
const island = demo?.querySelector<HTMLElement>('[data-island]');

if (demo && island) {
  const sizes = JSON.parse(island.dataset.sizes ?? '{}') as Record<string, Size>;
  const idle: State = { id: 'idle', w: 185, h: 32, r: 10, hold: 1 };
  const banner = (id: string, caption: string): State => ({ id, ...sizes.banner, r: 24, caption, hold: 1.3 });
  const big = (id: string): State => ({ id, ...sizes[id], r: 32, caption: id, hold: 2.6 });
  // A PR's life in banners and the live bar, the expanded views, then a PR's page and what
  // it does; and back to the notch.
  const states: State[] = [
    idle,
    banner('story-draft', 'banner'),
    banner('story-failed', 'banner'),
    banner('story-ready', 'banner'),
    { id: 'live', ...sizes.live, r: 12, caption: 'live', hold: 1.8 },
    banner('story-merged', 'live'),
    big('list'),
    big('board'),
    big('page'),
    big('merge'),
    big('checks'),
    big('diff'),
    big('share'),
  ];
  const image = (id: string) => island.querySelector<HTMLImageElement>(`img[data-state="${id}"]`);
  const caption = (id?: string) => (id ? demo.querySelector<HTMLElement>(`[data-step="${id}"]`) : null);

  // As large as its column allows above the caption, never larger than the app draws it.
  const fit = (state: State) =>
    Math.max(
      0.25,
      // Room below for the caption and the carousel's buttons.
      Math.min(1, (demo.clientWidth - 16) / state.w, (demo.clientHeight - 176) / state.h),
    );
  const shapeOf = (state: State) => ({
    width: state.w,
    height: state.h,
    '--r': `${state.r}px`,
    '--ear': state.id === 'idle' ? 0 : 1,
    '--s': fit(state),
  });
  const show = (state: State) => {
    gsap.set(island, shapeOf(state));
    island.querySelectorAll<HTMLImageElement>('img[data-state]').forEach((img) => {
      gsap.set(img, { opacity: img.dataset.state === state.id ? 1 : 0 });
    });
  };

  // The carousel's parts: one per caption, in order.
  const parts = [...new Set(states.map((state) => state.caption).filter(Boolean))] as string[];
  const carousel = demo.querySelector<HTMLElement>('[data-carousel]');
  const count = carousel?.querySelector<HTMLElement>('[data-count]');

  if (still) {
    // Without motion, the island shows the board, the view with the most in it.
    const board = states.find((state) => state.id === 'board') ?? idle;
    show(board);
    const text = caption(board.caption);
    if (text) gsap.set(text, { autoAlpha: 1 });
  } else {
    show(idle);
    const MORPH = 0.6;
    const tl = gsap.timeline({ repeat: -1, delay: 1.6, defaults: { ease: 'power2.inOut' } });
    // Where each part starts, for the carousel: a moment before its first capture opens.
    const starts: number[] = [];
    let at = 0;
    let shown: HTMLElement | null = null;
    [...states, idle].forEach((state, i, all) => {
      if (i > 0) {
        const previous = all[i - 1];
        // The shape grows or shrinks and rescales to fit; the new capture fades in as the old
        // one leaves.
        tl.to(island, { ...shapeOf(state), '--s': () => fit(state), duration: MORPH }, at);
        const out = image(previous.id);
        if (out) tl.to(out, { opacity: 0, duration: 0.25 }, at);
        const into = image(state.id);
        if (into) tl.fromTo(into, { opacity: 0 }, { opacity: 1, duration: 0.35 }, at + 0.18);
        // A caption changes only when the part of the story does.
        const text = caption(state.caption);
        if (text !== shown) {
          if (shown) tl.to(shown, { autoAlpha: 0, y: -8, duration: 0.25 }, at);
          if (text) {
            tl.fromTo(text, { autoAlpha: 0, y: 10 }, { autoAlpha: 1, y: 0, duration: 0.35 }, at + 0.3);
            starts.push(at);
          }
          shown = text;
        }
        at += MORPH;
      }
      at += state.hold;
    });

    // Back and on, like the live bar in the app: jump to the start of a part and keep
    // playing from there.
    const current = () => {
      const time = tl.time();
      let index = 0;
      starts.forEach((start, i) => {
        if (time >= start) index = i;
      });
      return index;
    };
    const go = (index: number) => {
      const target = (index + starts.length) % starts.length;
      // Land just before the part opens, so it opens as it does when it plays.
      tl.play(Math.max(0, starts[target] - 0.01), false);
    };
    if (carousel && count && starts.length === parts.length) {
      carousel.hidden = false;
      carousel.querySelector('[data-prev]')?.addEventListener('click', () => {
        // Back from the start of a part goes to the part before; from later in it, to its start.
        const index = current();
        go(tl.time() - starts[index] < 0.8 ? index - 1 : index);
      });
      carousel.querySelector('[data-next]')?.addEventListener('click', () => go(current() + 1));
      let last = -1;
      tl.eventCallback('onUpdate', () => {
        const index = current();
        if (index !== last) {
          last = index;
          count.textContent = `${index + 1}/${starts.length}`;
        }
      });
    }
    // Rescale when the window changes; stop when nobody's looking.
    window.addEventListener('resize', () => tl.invalidate());
    document.addEventListener('visibilitychange', () => (document.hidden ? tl.pause() : tl.resume()));
  }
}

/* ---------- Copy buttons ---------- */

/** Copies text, falling back to the older copy command where the clipboard API is blocked. */
async function copyText(text: string): Promise<boolean> {
  try {
    await navigator.clipboard.writeText(text);
    return true;
  } catch {
    const field = document.createElement('textarea');
    field.value = text;
    field.setAttribute('readonly', '');
    field.style.position = 'fixed';
    field.style.opacity = '0';
    document.body.append(field);
    field.select();
    const copied = document.execCommand('copy');
    field.remove();
    return copied;
  }
}

// The install command button: copy, then show the check for a moment. If copying isn't
// allowed at all, select the command so Cmd-C works.
document.querySelectorAll<HTMLButtonElement>('[data-micro-copy]').forEach((button) => {
  const status = button.querySelector('[role="status"]');
  let timer = 0;
  button.addEventListener('click', async () => {
    if (await copyText(button.dataset.microCopy ?? '')) {
      button.classList.add('is-copied');
      if (status) status.textContent = 'Copied';
      window.clearTimeout(timer);
      timer = window.setTimeout(() => {
        button.classList.remove('is-copied');
        if (status) status.textContent = '';
      }, 1600);
    } else {
      const command = button.querySelector('.micro-command');
      if (command) window.getSelection()?.selectAllChildren(command);
      if (status) status.textContent = 'Command selected; press Command-C to copy';
    }
  });
});

document.querySelectorAll<HTMLElement>('[data-copy]').forEach((block) => {
  const button = block.querySelector('button');
  button?.addEventListener('click', async () => {
    if (await copyText(block.dataset.copy ?? '')) {
      block.classList.add('is-copied');
      button.textContent = 'Copied';
      window.setTimeout(() => {
        block.classList.remove('is-copied');
        button.textContent = 'Copy';
      }, 1600);
    } else {
      button.textContent = 'Select and copy';
    }
  });
});
