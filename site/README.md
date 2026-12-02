# GitIsle website

The landing page for GitIsle: Astro (static) and GSAP, in the style of the app.

```sh
cd site
npm install
npm run dev      # http://localhost:4321
npm run build    # writes dist/
```

## How the page works

- The page is GitIsle's island. A canvas behind everything draws the sea and a
  moving shore around one element, the notch (`src/components/Notch.astro`,
  `src/scripts/shore.ts`). In the hero the notch fills the window in black; as
  you scroll it collapses into a notch at the top of the page, then opens into
  the island and morphs between real captures of the app in
  `src/assets/island/`, with a caption for each state
  (`src/scripts/landing.ts`). As the maker section comes in, the tide rises
  and the notch goes under.
- With reduced motion, the page is the sea with the notch at rest, every
  caption shows in order, and the water stands still.

## Refreshing the island captures

The captures come from the app's own preview mode, in an English locale:

```sh
bash scripts/build-app.sh
GITISLE_PREVIEW_LABEL="Updated just now" dist/GitIsle.app/Contents/MacOS/GitIsle \
  --snapshot "$PWD/.artifacts/list.png" -AppleLocale en_US -AppleLanguages "(en)"
```

Use `--collapsed` or `--board` for the other states. The PR page states come from
`--details demo6` (page), `--details demo1 --dropdown pr-state-demo1` (merge),
`--details demo2 --log unit` (checks) and `--share demo6 several card` with
`GITISLE_CARD_TITLE="Island polish"` (share). The banner
step plays five announcements; capture each with `--event opened`, `ready`,
`merged`, `failed`, and `review`, saved as `banner-<kind>.png`. Then crop each capture to the island body: 52 px from each side and 32 px from
the bottom (the capture's margin plus the notch corners), and update
`src/assets/island/sizes.json` with the cropped size in points.

## Social image and icons

`public/og.png`, the link preview for X, LinkedIn and the rest, is rendered
from `og/og.html` with headless Chrome at 2x:

```bash
./og/render.sh
```

Slack sometimes shows the preview as a square thumbnail cropped from the
centre, so it gets its own image: `og/og-square.html`, rendered to
`public/og-square.png`, keeps everything in the middle square. On Vercel,
`vercel-output-config.json` serves it at `/og.png` to Slack's user agents;
everyone else, and any other host, gets the wide `og.png`. Slack and others
cache previews by URL, so bump the `?v=` in `src/layouts/Base.astro` whenever
an image changes.

`public/favicon.ico` (16, 32 and 48 px), `apple-touch-icon.png`, and the web
manifest's `icon-192.png` and `icon-512.png` are made from `../assets/logo.png`.

## Deploying

The site lives at <https://gitisle.ppazosp.dev>. `.github/workflows/site.yml`
deploys it to Vercel whenever a change under `site/` lands on `main`; app-only
changes never trigger it, and pull requests only check that it builds. The site is
built on GitHub and uploaded prebuilt, so `VERCEL_TOKEN` can be a token scoped to
just this Vercel project; `VERCEL_ORG_ID` and `VERCEL_PROJECT_ID` identify it.
The Vercel project's Root Directory is `site`, and `vercel.json` turns off
Vercel's own Git deployments, so the workflow is the only deployer.

The site is static, so any host works: build it and serve `site/dist`.
Canonical and Open Graph URLs point at the production domain; set `SITE_URL` at
build time to use another.
