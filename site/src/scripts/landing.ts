import { gsap } from 'gsap';
import { ScrollTrigger } from 'gsap/ScrollTrigger';
import { SplitText } from 'gsap/SplitText';
import { startShore } from './shore';

gsap.registerPlugin(ScrollTrigger, SplitText);
ScrollTrigger.config({ ignoreMobileResize: true });

const mm = gsap.matchMedia();
const MOTION = '(prefers-reduced-motion: no-preference)';

/* ---------- The island ---------- */
// One element is the notch all the way down: the black of the hero, the notch it collapses
// into, and the island it opens into for each feature. The canvas behind draws the sea and
// a shore around it, wherever it is and whatever its size.

const root = document.documentElement;
const still = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
/** The share card's sea below its notch, which the shore's bands are drawn for. */
const CARD_SHORE = 142;
/** The hero's sand at the sides and sea below: both grow with the window, within limits. */
const heroShore = () => {
  const side = Math.min(44, Math.max(12, window.innerWidth * 0.028));
  const bottom = Math.min(150, Math.max(92, window.innerHeight * 0.15));
  root.style.setProperty('--side', `${Math.round(side)}px`);
  root.style.setProperty('--shore', `${Math.round(bottom)}px`);
  return { side, bottom, ring: bottom / CARD_SHORE };
};
/** The shore around the notch once it's the app's: a wide beach, so the island stands well
 * clear of the black. */
const APP_RING = 0.8;
/** Extra sand around the app's notch, in points, so the island is mostly beach. */
const APP_BEACH = 44;

const island = document.querySelector<HTMLElement>('[data-island]');
const shoreCanvas = document.querySelector<HTMLCanvasElement>('[data-shore]');
// How wide the notch's shore is now; the story narrows it, the tide takes it away.
const ring = { k: still ? APP_RING : heroShore().ring, beach: still ? APP_BEACH : 0 };
const shore =
  shoreCanvas && island
    ? startShore(
        shoreCanvas,
        () => {
          const rect = island.getBoundingClientRect();
          const style = getComputedStyle(island);
          const scale = parseFloat(style.getPropertyValue('--s')) || 1;
          const radius = (parseFloat(style.getPropertyValue('--r')) || 10) * scale;
          const fade = parseFloat(style.opacity) || 0;
          return { rect, radius, ring: ring.k * fade, beach: ring.beach * fade };
        },
        !still,
      )
    : null;

// The tide rises as the maker comes in: the shore goes under and the notch sinks with it.
const maker = document.querySelector<HTMLElement>('#maker');
if (island && maker) {
  gsap.fromTo(
    island,
    { autoAlpha: 1 },
    {
      autoAlpha: 0,
      ease: 'none',
      immediateRender: false,
      scrollTrigger: {
        trigger: maker,
        start: 'top 85%',
        end: 'top 35%',
        scrub: still ? true : 0.8,
        onUpdate: () => shore?.redraw(),
      },
    },
  );
}

/* ---------- The story: the notch opens into the island ---------- */

/** Room for a caption under the island: its block and the space around it. */
const CAPTION_SPACE = 120 + 36 + 56;

type Size = { w: number; h: number };
/** One shape of the notch. Captures in a row with the same caption play under it. */
type State = {
  id: string;
  w: number | (() => number);
  h: number | (() => number);
  r: number | (() => number);
  ring?: number | (() => number);
  caption?: string;
};

const hero = document.querySelector<HTMLElement>('.hero');
const story = document.querySelector<HTMLElement>('[data-story]');

if (hero && story && island) {
  const sizes = JSON.parse(island.dataset.sizes ?? '{}') as Record<string, Size>;
  const value = (v: number | (() => number)) => (typeof v === 'function' ? v() : v);
  // The hero: the whole window is the notch, its shore around it.
  const heroState: State = {
    id: 'hero',
    w: () => window.innerWidth - heroShore().side * 2,
    h: () => window.innerHeight - heroShore().bottom,
    r: () => 58 * heroShore().ring,
    ring: () => heroShore().ring,
  };
  const idle: State = { id: 'idle', w: 185, h: 32, r: 10 };
  const banner = (id: string, caption: string): State => ({ id, ...sizes.banner, r: 24, caption });
  const big = (id: string): State => ({ id, ...sizes[id], r: 32, caption: id });
  // The hero collapses into the notch; then one PR's life, the expanded views, a PR's page
  // and what it does; and the island closes back into the notch.
  const states: State[] = [
    heroState,
    { ...idle, caption: 'idle' },
    banner('story-draft', 'banner'),
    banner('story-readyForReview', 'banner'),
    banner('story-failed', 'banner'),
    banner('story-ready', 'banner'),
    banner('story-queued', 'live'),
    { id: 'live', ...sizes.live, r: 12, caption: 'live' },
    banner('story-merged', 'live'),
    big('list'),
    big('board'),
    big('page'),
    big('merge'),
    big('checks'),
    big('diff'),
    big('share'),
    idle,
  ];
  const image = (id: string) => island.querySelector<HTMLImageElement>(`img[data-state="${id}"]`);
  const caption = (id?: string) => (id ? story.querySelector<HTMLElement>(`[data-step="${id}"]`) : null);

  const pad = () => parseFloat(getComputedStyle(root).getPropertyValue('--pad')) || 20;
  // As large as the window allows above the caption, never larger than the app draws it.
  const fit = (state: State) => {
    if (state.id === 'hero') return 1;
    const byWidth = (window.innerWidth - 2 * pad() - 24) / value(state.w);
    const byHeight = (window.innerHeight - CAPTION_SPACE) / value(state.h);
    return Math.max(0.3, Math.min(1, byWidth, byHeight));
  };
  const shapeOf = (state: State) => ({
    width: value(state.w),
    height: value(state.h),
    '--r': `${value(state.r)}px`,
    '--ear': state.id === 'idle' || state.id === 'hero' ? 0 : 1,
    '--s': fit(state),
  });

  const setState = (state: State) => {
    gsap.set(island, shapeOf(state));
    ring.k = state.ring ? value(state.ring) : APP_RING;
    ring.beach = state.id === 'hero' ? 0 : APP_BEACH;
    island.querySelectorAll<HTMLImageElement>('img[data-state]').forEach((img) => {
      gsap.set(img, { opacity: img.dataset.state === state.id ? 1 : 0 });
    });
  };

  mm.add(MOTION, () => {
    story.classList.remove('is-static');
    setState(heroState);
    const refit = () => {
      if (window.scrollY < 4) setState(heroState);
    };
    window.addEventListener('resize', refit);

    // Intro: the headline rises word by word, then the rest.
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

    const STEP = 1.2;
    // A capture that continues the caption before it holds for less.
    const FOLLOW = 0.75;
    const continues = (i: number) => i > 0 && states[i - 1].caption === states[i].caption;
    const lengthOf = (i: number) => (continues(i) ? FOLLOW : STEP);
    const total = states.reduce((sum, _, i) => sum + lengthOf(i), 0);
    // The story is as long to scroll as it has steps; it starts as the page does, so the
    // hero collapses with the first scroll.
    const size = () =>
      story.style.setProperty(
        '--story-h',
        `${Math.round(window.innerHeight * ((total / STEP) * 0.85 - 1))}px`,
      );
    size();
    ScrollTrigger.addEventListener('refreshInit', size);

    const tl = gsap.timeline({
      defaults: { ease: 'none' },
      scrollTrigger: {
        trigger: story,
        start: 'top bottom',
        end: 'bottom bottom',
        scrub: 0.6,
        invalidateOnRefresh: true,
        onUpdate: () => shore?.redraw(),
      },
    });

    // The headline and its buttons leave as the black gathers into the notch.
    tl.to('.hero-copy', { y: -60, autoAlpha: 0, duration: 0.5 }, 0.05);

    let at = 0;
    let captionAt = at;
    states.forEach((state, i) => {
      const length = lengthOf(i);
      if (i > 0) {
        const previous = states[i - 1];
        const collapse = previous.id === 'hero';
        const morphAt = collapse ? 0.1 : at - 0.35;
        const duration = collapse ? 0.9 : 0.5;
        // The shape grows or shrinks and rescales to fit; its shore follows; the new capture
        // fades in as the old one leaves.
        tl.to(island, { ...shapeOf(state), duration, ease: 'power2.inOut' }, morphAt);
        tl.to(
          ring,
          {
            k: state.ring ? value(state.ring) : APP_RING,
            beach: state.id === 'hero' ? 0 : APP_BEACH,
            duration,
            ease: 'power2.inOut',
          },
          morphAt,
        );
        const out = image(previous.id);
        if (out) tl.to(out, { opacity: 0, duration: 0.2 }, morphAt);
        const into = image(state.id);
        if (into) tl.fromTo(into, { opacity: 0 }, { opacity: 1, duration: 0.3 }, morphAt + 0.12);
      }
      // The navigation makes way while the island is open wide, and comes back as it closes.
      if (state.id === 'list') tl.to('.nav', { autoAlpha: 0, duration: 0.3 }, at - 0.35);
      if (i === states.length - 1) tl.to('.nav', { autoAlpha: 1, duration: 0.3 }, at - 0.35);
      if (!continues(i)) captionAt = at;
      at += length;
      // A caption shows from its first capture until its last one ends.
      const last = i === states.length - 1 || states[i + 1].caption !== state.caption;
      const text = caption(state.caption);
      if (!last || !text) return;
      tl.fromTo(text, { autoAlpha: 0, y: 16 }, { autoAlpha: 1, y: 0, duration: 0.3, ease: 'power2.out' }, captionAt);
      tl.to(text, { autoAlpha: 0, y: -12, duration: 0.25 }, at - 0.4);
    });

    return () => {
      window.removeEventListener('resize', refit);
      ScrollTrigger.removeEventListener('refreshInit', size);
    };
  });

  // Without motion the page is the sea, the notch stays a notch, and every caption shows.
  mm.add('(prefers-reduced-motion: reduce)', () => {
    story.classList.add('is-static');
    setState(idle);
    story.querySelectorAll<HTMLElement>('.caption').forEach((el) => gsap.set(el, { autoAlpha: 1 }));
  });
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

/* ---------- Section reveals ---------- */

mm.add(MOTION, () => {
  gsap.set('.reveal', { y: 32, autoAlpha: 0 });
  ScrollTrigger.batch('.reveal', {
    start: 'top 88%',
    once: true,
    onEnter: (els) => gsap.to(els, { y: 0, autoAlpha: 1, duration: 0.9, ease: 'power3.out', stagger: 0.08 }),
  });
});
